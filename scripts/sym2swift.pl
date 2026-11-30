#!/usr/bin/env perl

# sym2swift.pl - convert linker symbol files to the swift (beebasm) format
# that decode6502 --labels reads:  [{'name':12345L,'name2':678L}]
#
# Usage: sym2swift.pl [-16] [-c] symfile... > labels.swift
#
# Input formats (detected from the contents):
#   vlink map (-M)       "Symbols of <section>:" lists, each symbol marked
#                        global/local, plus the per-object section ranges
#                        under "Files:". Preferred for vbcc/vasm programs.
#   ld65 debug file      ld65 --dbgfile (needs ca65 -g). Gives cheap-local
#                        parents, .proc scopes and segments. Preferred for
#                        ca65 programs.
#   DEF name 01ABCD      vlink -symfile -symfmt "DEF %s %06llx", ld65map2noi
#   al 01ABCD .name      ld65 -Ln (VICE label file)
#
# Local names are written as global.local:
#   vlink map   a local symbol takes the name of the last global at or
#               below it in the same object's section, so vbcc's l623 in
#               _colcheck becomes _colcheck.l623 and the library's two
#               "loop" labels become ___muluint32.loop / ___muluint16.loop.
#               A local with no global before it in its section keeps its
#               own name, except vbcc's lNNN labels, which are dropped.
#   ld65 .dbg   cheap locals (@ret) take their parent label's name, and
#               labels inside a .proc take the scope path:
#               handle_nat_cop.cop_dispatch_int.@ret.
#   al (-Ln)    no scope information, so each @label takes the last
#               non-@ label below it in the same file.
#   DEF         no local/global information: lNNN dropped, names as is.
#
# Constants are dropped:
#   vlink map   "abs" symbols (e.g. COP_00_OPWRC = 0) and the "Linker
#               symbols" (_text, _end, RAMSIZE, ...).
#   ld65 .dbg   "=" equates and imports. Labels defined with ":=" and no
#               segment are kept, at lower priority than labels in a
#               segment. They are a mix: hardware registers, MOS vectors
#               and entry points (OSBYTE), the zero-page trampolines, but
#               also numbers (ernNotImpl, DPCOP_Y). Order among them:
#               absolute, then exported zero page, then other zero page.
#               -c drops them all.
#
# The first file wins when two symbols share an address; within a file,
# globals win over locals and segment labels over ":=" labels.
#
# -16  keep only the low 16 bits of each address (for a decode6502 that
#      keys its profilers on the 16-bit PC). Banks then collide; list the
#      program you're profiling first.
# -c   ld65 .dbg only: drop ":=" labels that have no segment.

use strict;
use warnings;

my $mask = 0xFFFFFF;
my $no_const = 0;
while (@ARGV && $ARGV[0] =~ /^-/) {
	my $o = shift;
	if    ($o eq '-16') { $mask = 0xFFFF; }
	elsif ($o eq '-c')  { $no_const = 1; }
	else  { die "unknown option $o\n"; }
}

my %sym;	# address -> name, first one in wins

# add a file's symbols: each is [addr, prio, name]; lower prio wins
sub add_syms {
	my @list = @_;
	my $i = 0;
	for my $s (sort { $a->[1] <=> $b->[1] || $a->[3] <=> $b->[3] }
	           map { [@$_, $i++] } @list) {
		my ($addr, undef, $name) = @$s;
		next if $name =~ /'/;		# the swift parser can't quote these
		$sym{$addr & $mask} //= $name;
	}
}

#------------------------------------------------------------- vlink map
sub read_vlink_map {
	my ($fh) = @_;
	my @ranges;	# [start, end) of each object's sections
	my @syms;	# [addr, global?, name]
	my $where = '';
	while (<$fh>) {
		if (/^Files:/)            { $where = 'files'; next; }
		if (/^Symbols of /)       { $where = 'syms';  next; }
		if (/^Linker symbols:/)   { $where = '';      next; }
		if ($where eq 'files' && /^  (.+?):\s+(.*)\s+hex\s*$/) {
			for my $sec (split /,\s*/, $2) {
				next unless $sec =~ /\s([0-9a-f]+)\(([0-9a-f]+)\)$/;
				my ($start, $size) = (hex $1, hex $2);
				push @ranges, [$start, $start + $size] if $size;
			}
		} elsif ($where eq 'syms'
		         && /^\s+0x([0-9a-f]+)\s+(\S+):\s+(global|local)\s+(reloc|abs)/) {
			next if $4 eq 'abs';
			push @syms, [hex $1, $3 eq 'global', $2];
		}
	}

	# sort by address, globals first; then group by section range
	@syms = sort { $a->[0] <=> $b->[0] || $b->[1] <=> $a->[1] } @syms;
	@ranges = sort { $a->[0] <=> $b->[0] } @ranges;
	my @out;
	my ($r, $cur_range, $cur_global) = (0, -1, undef);
	for my $s (@syms) {
		my ($addr, $global, $name) = @$s;
		# find the range holding this address (ranges don't overlap)
		$r++ while $r < @ranges && $ranges[$r][1] <= $addr;
		my $in = ($r < @ranges && $ranges[$r][0] <= $addr) ? $r : -1;
		if ($in != $cur_range) {
			($cur_range, $cur_global) = ($in, undef);
		}
		if ($global) {
			$cur_global = $name if $in >= 0;
			push @out, [$addr, 0, $name];
		} elsif (defined $cur_global) {
			push @out, [$addr, 1, "$cur_global.$name"];
		} elsif ($name !~ /^l\d+$/) {
			push @out, [$addr, 1, $name];
		}
	}
	return @out;
}

#------------------------------------------------------------ ld65 .dbg
sub read_ld65_dbg {
	my ($fh) = @_;
	my (%scope, %sym, %exported);
	while (<$fh>) {
		next unless /^(scope|sym)\t(.*)$/;
		my ($kind, $fields, %f) = ($1, $2);
		while ($fields =~ /(\w+)=("[^"]*"|[^,]*)/g) {
			my ($k, $v) = ($1, $2);
			$v =~ s/^"(.*)"$/$1/;
			$f{$k} = $v;
		}
		if ($kind eq 'scope') {
			$scope{$f{id}} = \%f;
		} else {
			$sym{$f{id}} = \%f;
			$exported{$f{exp}} = 1 if defined $f{exp};
		}
	}

	my %full;
	my $scope_path = sub {
		my ($id, $self) = @_;
		my @names;
		while (defined $id && $scope{$id}) {
			my $sc = $scope{$id};
			# a .proc's own label sits in the parent scope; skip the
			# scope named after the symbol itself
			unshift @names, $sc->{name}
				if $sc->{name} ne '' && !(defined $sc->{sym} && defined $self && $sc->{sym} eq $self);
			$id = $sc->{parent};
		}
		return @names;
	};
	my $fullname;
	$fullname = sub {
		my ($id) = @_;
		return $full{$id} if exists $full{$id};
		my $s = $sym{$id};
		my $n;
		if (defined $s->{parent}) {
			$n = $fullname->($s->{parent}) . '.' . $s->{name};
		} elsif ($exported{$id}) {
			$n = $s->{name};
		} else {
			$n = join('.', $scope_path->($s->{scope}, $id), $s->{name});
		}
		return $full{$id} = $n;
	};

	my @out;
	for my $id (keys %sym) {
		my $s = $sym{$id};
		next unless ($s->{type} // '') eq 'lab' && defined $s->{val};
		my $prio;
		if (defined $s->{seg}) {
			$prio = defined $s->{parent} ? 1 : 0;
		} else {
			next if $no_const;
			# zero page ":=" labels are mostly offsets (DPCOP_Y = 1), but
			# the trampolines at 00 008A/008D are real code; exported
			# ones rank above the rest
			$prio = ($s->{addrsize} // '') ne 'zeropage' ? 2
			      : $exported{$id} ? 3 : 4;
		}
		push @out, [hex $s->{val}, $prio, $fullname->($id)];
	}
	# keys() order is random; make ties repeatable
	return sort { $a->[0] <=> $b->[0] || $a->[2] cmp $b->[2] } @out;
}

#------------------------------------------------- DEF / al text formats
sub read_text {
	my ($fh, $first) = @_;
	my @syms;
	for ($first, <$fh>) {
		next unless defined;
		my ($name, $addr);
		if (/^DEF\s+(\S+)\s+([0-9A-Fa-f]{1,6})\b/) {
			($name, $addr) = ($1, hex $2);
		} elsif (/^al\s+([0-9A-Fa-f]{1,6})\s+\.(\S+)/) {
			($name, $addr) = ($2, hex $1);
		} else {
			next;
		}
		next if $name =~ /^l\d+$/
			|| $name =~ /^_+(e?bss|nbss|nebss|e?text|e?data|end|heap|heapend|DBR_init)$/;
		push @syms, [$addr, $name];
	}
	my @out;
	my $last;
	for my $s (sort { $a->[0] <=> $b->[0] } @syms) {
		my ($addr, $name) = @$s;
		if ($name =~ /^@/) {
			push @out, [$addr, 1, defined $last ? "$last.$name" : $name];
		} else {
			$last = $name;
			push @out, [$addr, 0, $name];
		}
	}
	return @out;
}

#------------------------------------------------------------------ main
for my $fn (@ARGV) {
	open(my $fh, '<', $fn) or die "Cannot open $fn: $!\n";
	my $first = <$fh>;
	$first = '' unless defined $first;
	if ($first =~ /^version\s+major=/i) {
		add_syms(read_ld65_dbg($fh));
	} elsif ($first =~ /^\S.*needed due to/ || $first =~ /^Files:/) {
		# vlink map: rewind so the reader sees every line
		seek($fh, 0, 0);
		add_syms(read_vlink_map($fh));
	} else {
		add_syms(read_text($fh, $first));
	}
	close $fh;
}

print "[{", join(",", map { "'$sym{$_}':${_}L" } sort { $a <=> $b } keys %sym), "}]\n";
