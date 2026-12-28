#!/bin/perl
use strict;
use warnings;
use XML::LibXML;
use File::Spec::Functions 'catfile';
use File::Basename;
use Data::Dumper;

# This script takes a set of "Tiled" maps (including layers) and tilesets and produces the following sets of files:
# CutDefs: XML definitions to feed to the tilecutter script to cut up the 
#		source graphics into Blitter compatible bitmaps there are two sets of
#		cutdefs produced, one for back (non-masked) layer and another for the
#		front (masked) layer   
# Binary maps: For each source map there are produced three binary game maps, 
#		one for each back/front layer and one for properties each has one
#		byte per location
#		The bytes in the front / back layers are the indices to the images
#       in the bitmaps produced by the tilecutter script
#
# Mapping tile ids
# ================
# The ids for tiles used require some explanation as they have differing bases
# depending on the context
# Tileset-id: "_tsid" - these are indexed by column then row from the top-left
# of a tileset's image. These are scoped only within a specific tileset. 
# Numbering (re)starts at 0! for each tileset (c.f. global ids which start at 1)
# Global-id: "_gid" - these are scoped to a map. Numbering starts at 1 for 
# tilese from the first tileset referenced by a map then at 
# 1+{1st tileset count} for the 2nd and so on. The numbering in source map 
# data is in global order
# Layer-id: "_lid" - these are scoped to a layer (front/back) and start at 1
# these are the ids that are used in the output binary maps - these ids are 
# shared between all maps when output in binary but not between layers!
# The _lid is effectively an index into the relevant bitmap. Like globals
# ids layer ids start at 1 with 0 meaning empty

my %colldefs = (
	triggers => {
		ctype => "mapdef_trigger_base_t"
	},
	patches => {
		ctype => "mapdef_patch_t"
	}
);

my %objtypes = (
	Teleport => {
		collection => "triggers",
		ctype => "mapdef_trigger_teleport_t",		
		props => {
			collide => { default => "0" },
			map_def => { required => 1 }, 
			dest_x => { required => 1},
			dest_y => { required => 1}
		},
		template => '{ { { $x, $y }, { $w, $h } }, $collide, TRIGTYPE_TELEPORT }, &${map_def}_def, { $dest_x, $dest_y }'
	},
	SetFlag => {
		collection => "triggers",
		ctype => "mapdef_trigger_flag_t",
		props => {
			collide => {default => "0"},
			flag => {required => 1}
		},
		template => '{ { { $x, $y }, { $w, $h } }, $collide, TRIGTYPE_SET }, $flag'
	},
	UnsetFlag => {
		collection => "triggers",
		ctype => "mapdef_trigger_flag_t",
		props => {
			collide => {default => "0"},
			flag => {required => 1}
		},
		template => '{ { { $x, $y }, { $w, $h } }, $collide, TRIGTYPE_UNSET }, $flag'
	},
	Patch => {
		collection => "patches",
		ctype => "mapdef_patch_t",
		props => {
			flag => {required => 1}
		},
		template => '{ { $x, $y }, { $w, $h } }, $flag'
	}
);



my %tileflags = (
	above => 0x80
	);


sub Usage {

	while (my $x = shift) {
		print STDERR "$x\n";
	}

	die "
makemaps.pl <flags.txt> <output directory> <group name> <map binary offset> <palette> <maps>...\n
		";

}


while (scalar @ARGV && $ARGV[0] =~ /^-/) {

	my $sw = shift;

	if ($sw =~ /^-(-?)h/)
	{
		Usage;
	}
	else {
		die "unknown switch $sw";
	}
	
}

if (scalar @ARGV < 2) {
	Usage "Too few arguments"
}

my $fn_flags=shift or Usage "No flags file specified";

-f "$fn_flags" or Usage "Flags file \"$fn_flags\" doesn't exist";

my $dir_out=shift or Usage "No output directory specified";

-d "$dir_out" or Usage  "Output directory \"$dir_out\" does not exist";

my $group_name=shift or Usage "No group namespecified";

my $map_bin_offs = shift;

my $fn_pal_in = shift or Usage "No palette file specified";
my $xel_pal = read_palette($fn_pal_in);

my $fn_backcuts=catfile($dir_out, "back.cutdefs");
my $fn_frontcuts=catfile($dir_out, "front.cutdefs");

my $tilesz_x = -1;
my $tilesz_y = -1;
my @tilesets = ();		
my $embed = 0;			# highest {n} of embeded tilesets

my @maps = ();

my @flagavail = ();
my %flagind = ();
my $flagstate =0;
my $flagmax = -1;
my $lno = 1;
my $prev_flag_index = -1;
open(my $fh_flagin, "<", $fn_flags) or die "Cannot open $fn_flags for input : $!";

while(<$fh_flagin>) {
	my $l = $_;
	$l =~ s/#.*//;
	$l =~ s/[\r\n\s]+$//;
	

	if (!$l) {
		# whitespace - ignored
	} elsif ($l =~ /^\[\s*(.*?)\s*\]\s*$/) {
		# new section
		my $sn = $1;
		if ($sn eq "FLAGS") {
			$flagstate = 1;
		} else {
			die "Unknown section in flags file \"$sn\" : $lno";
		}
	} elsif ($flagstate == 1 && $l =~ /^([\w_]+)\s*=\s*(\d+)$/) {
		my ($flag, $index) = ($1, $2);
		if ($index <= $prev_flag_index) {
			die "Bad flag \"$flag\" index($index) < previous($prev_flag_index) : $lno"
		}

		if ($index > $prev_flag_index + 1) {
			push @flagavail, ($prev_flag_index + 1 .. $index - 1);
		}
		$flagind{$flag} = $index;
		$prev_flag_index = $index;
		$flagmax = $index;

	} else {
		die "Unrecognised line \"$l\": $lno";
	}

	$lno++
}

close($fh_flagin);




foreach my $fn_inmap (@ARGV) {
	my $bn = fileparse($fn_inmap, qr/\.[^.]*/);

	print "===MAP: $bn\n";

	my ($x,$indir,$y) = fileparse($fn_inmap);

	$indir = File::Spec->rel2abs(File::Spec->canonpath($indir));

	print "INPUTDIR = $indir\n";

	my $dom_intmx = XML::LibXML->new->parse_file($fn_inmap);

	my $xel_inmap = $dom_intmx->documentElement;

	$xel_inmap->localname eq "map" or die "Missing map element in tmx $fn_inmap";

	my $map = do_map($xel_inmap, $indir, $bn);
	$map->{name} = $fn_inmap;
	$map->{base_name} = $bn;
	push @maps, $map;
}

# now we've got all the maps read in, for each layer make the layer id sets
for (my $layer = 0; $layer <6; $layer++) {
	
	foreach my $ts (@tilesets) {
		my %empty = ();
		push @{$ts->{usages}}, \%empty;
	}


	# build up a list of used tiles in each tileset
	foreach my $map (@maps) {
		my $l = $map->{layers}[$layer];

		foreach my $t (@$l) {
			my $tsid = $t->{tsid};
			my $gid = $t->{gid};
			if ($gid) {
				my $ts = $t->{ts};
				my $u = $ts->{usages}->[$layer % 3];
				if (exists $u->{$tsid}) {
					$u->{$tsid}->{count} = $u->{$tsid}->{count} + 1;
				} else {
					$u->{$tsid} = {
						count => 1,
					};
				}
			}
		}
	}


	# ASSUMPTION: that this will process in the same order as the 
	# loop that creates cuts
	my $ix = 1;
	# assigned indices to the tiles these should be in tileset order
	# for sane cut definitions
	my @cuts = ();
	foreach my $ts (@tilesets) {
		foreach my $tsid (sort { $a <=> $b } keys %{$ts->{usages}->[$layer % 3]}) {
			$ts->{usages}->[$layer % 3]->{$tsid}->{lid} = $ix++;
		}
	}

	$ix <= 255 or die "Layer $layer - too many different tiles ($ix)";

	print "LAYER $layer has " . ($ix - 1) . " tiles\n";

	# construct the final game map for each layer

	foreach my $map (@maps) {

		my $l = $map->{layers}[$layer];

		my @olayer = ();

		foreach my $t (@$l) {
			my $tsid = $t->{tsid};
			my $gid = $t->{gid};
			if ($gid) {
				my $ts = $t->{ts};
				my $u = $ts->{usages}->[$layer % 3];
				if (exists $u->{$tsid}) {
					push @olayer, $u->{$tsid}->{lid};
				} else {
					die "UNEX: missing usage item for $tsid in $layer of map ${$map->{name}}";
				}
			} else {
				push @olayer, 0;
			}
		}

		# save binary map layer
		push @{$map->{outlayers}}, \@olayer;

	}

}

open(my $fh_flagout, ">", $fn_flags) or die "Cannot open $fn_flags for output : $!";

print $fh_flagout "[FLAGS]\n";

foreach my $k (sort({ $flagind{$a} <=> $flagind{$b}} keys(%flagind))) {
	print $fh_flagout "$k=$flagind{$k}\n";
}


close($fh_flagout);


my $tileflagsmask = 0; map { $tileflagsmask |= $_ } values(%tileflags);


my $fn_map = catfile($dir_out, $group_name . ".map");
open(my $fh_map, ">:raw:", $fn_map) or die "Cannot open $fn_map for output : $!";

my $fn_map_c = catfile($dir_out, $group_name . ".c");
my $fn_map_h = catfile($dir_out, $group_name . ".h");
open(my $fh_map_h, ">", $fn_map_h) or die "Cannot open $fn_map_h for output : $!";
open(my $fh_map_c, ">", $fn_map_c) or die "Cannot open $fn_map_c for output : $!";
print $fh_map_h "#ifndef __MAP_${group_name}_H__\n";
print $fh_map_h "#define __MAP_${group_name}_H__\n";
print $fh_map_h "#include \"mapdef.h\"\n";
print $fh_map_c "#include \"mapdef.h\"\n";
print $fh_map_c "#include \"$group_name.h\"\n";
print $fh_map_c "#include <stddef.h>\n";

print $fh_map_h "\n";
print $fh_map_h "// state flag indices\n";

foreach my $flag (sort { $flagind{$a} <=> $flagind{$b} } keys(%flagind)) {
	print $fh_map_h "#define FLAG_" . uc($flag) . " " . $flagind{$flag} . "\n";
}

printf $fh_map_h "#define FLAG_COUNT %d\n", $flagmax + 1;

print $fh_map_h "\n";

my $bin_offs_rtot = 0;

foreach my $map (@maps) {
	# make header file


	print $fh_map_h "extern mapdef_t $map->{base_name}_def;\n";

	print $fh_map_c "$map->{cinsts}\n";

	foreach my $ocollection (qw(triggers patches)) {
		my @objs = @{$map->{"objects"}->{$ocollection}};
		my $colldef = $colldefs{$ocollection};
		my $colldef_ctype = $colldef->{ctype};
		$colldef or die "No coldef for $ocollection";

		@objs = map({ "(const $colldef_ctype *)&$_"} @objs);

		push @objs, "NULL";

		printf $fh_map_c "const $colldef_ctype * const $map->{base_name}_${ocollection}[] = {\n";
		print $fh_map_c "\t" . join(" ,\n\t", @objs) . "\n";
		printf $fh_map_c "};\n"
	}


	printf $fh_map_c "\n";
	print $fh_map_c "mapdef_t $map->{base_name}_def = {\n";	
	printf $fh_map_c "\t(unsigned int)%s+%d,\n", $map_bin_offs, $bin_offs_rtot;
	print $fh_map_c "\t$map->{width}, //width\n";
	print $fh_map_c "\t$map->{height}, //height\n";
	print $fh_map_c "\t" . mapref($map, "north") . ",\n";
	print $fh_map_c "\t" . mapref($map, "south") . ",\n";
	print $fh_map_c "\t" . mapref($map, "east") . ",\n";
	print $fh_map_c "\t" . mapref($map, "west") . ",\n";

	foreach my $ot (qw(triggers patches)) {

		my @objs = @{$map->{"objects"}->{$ot}};

		if (scalar(@objs) != 0) {
			print $fh_map_c "\t$map->{base_name}_${ot},\n";
		} else {
			print $fh_map_c "\tNULL,\n";
		}

	}	

	print $fh_map_c "};\n";
	


	# save binary map layers 0..1
	for (my $layer = 0; $layer < 2; $layer++) {
		my $l = $map->{outlayers}->[$layer];
		print $fh_map pack("C*", @$l);
	}

	# the collision layer
	my $l = $map->{outlayers}->[2];
	my $ix = 0;
	for (my $row = 0; $row < $map->{height}; $row++) {
		for (my $col = 0; $col < $map->{width}; $col++) {
			my $v = $l->[$ix];
			($v & $tileflagsmask) and die "$v in collision layer too high > $tileflagsmask";
			foreach my $l (@{$map->{layers}}[0..2]) {
				my $x = $l->[$ix];
				my $tsid = $x->{tsid};
				if ($tsid) {
					my $props = $x->{ts}->{props}->{$tsid};
					foreach my $p (keys %{$props}) {
						if ($props->{$p} eq "true" && exists $tileflags{$p}) {
							$v |= $tileflags{$p};
#							print "$row $col $p $tileflags{$p} $v\n";
						}
					}		
				}
			}
			print $fh_map pack("C", $v);
			$ix++;
		}
	}

	# save binary map layers 0..1
	for (my $layer = 3; $layer < 5; $layer++) {
		my $l = $map->{outlayers}->[$layer];
		print $fh_map pack("C*", @$l);
	}

	# the collision layer
	$l = $map->{outlayers}->[5];
	$ix = 0;
	for (my $row = 0; $row < $map->{height}; $row++) {
		for (my $col = 0; $col < $map->{width}; $col++) {
			my $v = $l->[$ix];
			($v & $tileflagsmask) and die "$v in collision layer too high > $tileflagsmask";
			foreach my $l (@{$map->{layers}}[3..5]) {
				my $x = $l->[$ix];
				my $tsid = $x->{tsid};
				if ($tsid) {
					my $props = $x->{ts}->{props}->{$tsid};
					foreach my $p (keys %{$props}) {
						if ($props->{$p} eq "true" && exists $tileflags{$p}) {
							$v |= $tileflags{$p};
#							print "$row $col $p $tileflags{$p} $v\n";
						}
					}		
				}
			}
			print $fh_map pack("C", $v);
			$ix++;
		}
	}


	$bin_offs_rtot += 6 * $map->{height} * $map->{width};
}

printf $fh_map_h "#define MAP_GROUP_SIZE_%s %d\n", uc(${group_name}), $bin_offs_rtot;

print $fh_map_h "#endif\n";

close $fh_map_h;
close $fh_map_c;

close $fh_map;


# output tilecutter.xml

my $fn_tc = catfile($dir_out, $group_name . ".tilecuts.xml");

my $dom_tc =  XML::LibXML::Document->createDocument( "1.0", "UTF-8" );

my $xel_tc = $dom_tc->createElement("tile-cutter");
$dom_tc->setDocumentElement($xel_tc);
my $xel_pal2 = $xel_tc->appendChild($xel_pal);
$xel_pal2->setAttribute("file", "$group_name.pal");

my @layernames = ("back", "front", "collide");

# ASSUMPTION: that this will process in the same order as the 
# loop that assigns lids
for (my $layer = 0; $layer < 3; $layer++) {

	my $xel_dest = $dom_tc->createElement("dest");
	$xel_tc->appendChild($xel_dest);
	$xel_dest->setAttribute("file", "$group_name.$layernames[$layer].til");
	$xel_dest->setAttribute("size-x", $tilesz_x);
	$xel_dest->setAttribute("size-y", $tilesz_y);
	$xel_dest->setAttribute("mask", ($layer == 0)?"n":"y");

	my $lid = 1;
	foreach my $ts (@tilesets) {
		my $xel_src = $dom_tc->createElement("source");
		$xel_dest->appendChild($xel_src);
		$xel_src->setAttribute("file", $ts->{image});

		my $tile_spacing = $ts->{tile_spacing};
		my $tile_margin = $ts->{tile_margin};
		my $tile_count = $ts->{tile_count};
		my $tile_columns = $ts->{tile_columns};
		my $u = $ts->{usages}->[$layer];
		foreach my $tsid (sort { $a <=> $b } keys %{$ts->{usages}->[$layer]}) {
			my $x = $tile_margin + ($tsid % $tile_columns) * ($tile_spacing + $tilesz_x);
			my $y = $tile_margin + int($tsid / $tile_columns) * ($tile_spacing + $tilesz_y);

			$xel_dest->appendChild($dom_tc->createComment(sprintf("%d %X", $tsid, $lid)));			
			my $xel_move = $dom_tc->createElement("move");
			$xel_dest->appendChild($xel_move);			
			$xel_move->setAttribute("x", $x);
			$xel_move->setAttribute("y", $y);
			my $xel_cut = $dom_tc->createElement("cut");
			$xel_dest->appendChild($xel_cut);			
			$xel_cut->setAttribute("x", "1");
			$xel_cut->setAttribute("y", "1");
			$xel_cut->setAttribute("dir", "rd");
			$lid++;
		}
	}
}

$dom_tc->toFile($fn_tc, 2) or die "Error saving tile-cutter xml";


sub do_map {
	my ($xel_inmap, $indir, $mapname) = @_;
	
	# map properties
	my %mapproperties = ();
	foreach my $prop ($xel_inmap->findnodes("properties/property"))
	{
		$mapproperties{$prop->getAttribute("name")} = $prop->getAttribute("value");
	}

	my $tilesz_x = $xel_inmap->getAttribute("tilewidth") // 0;
	my $tilesz_y = $xel_inmap->getAttribute("tileheight") // 0;


	# map objects
	my %objects = ();
	my $cinsts = "";

	foreach my $ot (keys(%colldefs)) {
		$objects{$ot} = [];
	}

	my %colindeces = ();

OBJ:foreach my $xel_obj ($xel_inmap->findnodes("objectgroup/object")) {
		my $obj_id = $xel_obj->getAttribute("id") // 0;


		my $obj_x = $xel_obj->getAttribute("x") // 0;
		my $obj_y = $xel_obj->getAttribute("y") // 0;
		my $obj_w = $xel_obj->getAttribute("width") // 0;
		my $obj_h = $xel_obj->getAttribute("height") // 0;
		my $obj_type = $xel_obj->getAttribute("type");

		if (!$obj_type) {
			print STDERR "No type for object $obj_id in map $mapname\n";
			next;
		}

		print STDERR "OBJ: $obj_id $obj_x $obj_y\n";

		if ($obj_x % $tilesz_x != 0 or $obj_y % $tilesz_y != 0 or $obj_w % $tilesz_x !=0 or $obj_h % $tilesz_y !=0) {
			print STDERR "WARNING ignorning object $obj_id in map $mapname, must be placed on grid\n";
			next;
		}
		$obj_x = int($obj_x / $tilesz_x);
		$obj_y = int($obj_y / $tilesz_y);
		$obj_w = int($obj_w / $tilesz_x);
		$obj_h = int($obj_h / $tilesz_y);

		if ($obj_w <= 0 or $obj_h <= 0) {
			print STDERR "WARNING ignorning object $obj_id in map $mapname, bad width or height ($obj_w, $obj_h)\n";
			next;			
		}

		my $objdef = $objtypes{$obj_type};

		if (!$objdef) {
			print STDERR "WARNING ignorning object $obj_id in map $mapname, unknown type $obj_type\n";
			next;
		}


		my %props = (
			"x" => $obj_x,
			"y" => $obj_y,
			"w" => $obj_w,
			"h" => $obj_h			
		);
		foreach my $p (keys(%{$objdef->{props}})) {
			my $propdef = $objdef->{props}->{$p};
			my $xel_prop = $xel_obj->findnodes("properties/property[\@name='$p']");
			my $p_val;
			my $p_type;
			if ($xel_prop) {
				$xel_prop = $xel_prop->[0];
				$p_val = $xel_prop->getAttribute("value");
				$p_type = $xel_prop->getAttribute("propertytype") // "";
			} 

			if (!$xel_prop || !defined($p_val) || $p_val eq "") {
				if ($propdef->{required} || !exists($propdef->{default})) {
					print STDERR "ERROR: ignoring object $obj_id in map $mapname, missing property $p\n";
					next OBJ;
				} else {
					my $d = $propdef->{default};
					$props{$p} = $d;
				}
			} else {

				# assign "flag" indices
				if ($p_type eq "Flag") {
					if (!exists($flagind{$p_val})) {
						my $nv = shift @flagavail // ++$flagmax;
						$flagind{$p_val} = $nv;
					}

					$p_val = "FLAG_" . uc($p_val);
				}

				$props{$p} = $p_val;
			}
		}


		my $c_val = $objdef->{template};
		$c_val =~ s/\$\{?(\w+)\}?/$props{$1} \/\/ ''/ge;
		my $c_collection = $objdef->{collection};
		my $c_type = $objdef->{ctype};
		my $idx = $colindeces{$c_collection}++;
		my $c_name = "${mapname}_${c_collection}_${idx}";

		$cinsts = $cinsts . "const $c_type $c_name = { $c_val };\n";

		push @{$objects{$c_collection}}, $c_name;
		

	}

	my $gid = 1;

	#look for and process tilesets
	my @tsmap = ();
	foreach my $xel_ts ($xel_inmap->findnodes("tileset")) {
		my $ts = get_tileset($xel_ts, $indir);	
		my %tsc = ( firstgid => $gid, lastgid => $gid + $ts->{tile_count} - 1, tileset => $ts );
		$gid+=$ts->{tile_count};
		push @tsmap, \%tsc;
	}

	my $width = $xel_inmap->getAttribute("width") // 0;
	my $height = $xel_inmap->getAttribute("height") // 0;


	my @maplayers = ();	# this will contain the layers, each layer contains an array of arrays of hashes

	#read in the map's layers


	foreach my $layername (qw(back front coll patch_back patch_front patch_coll)) {

		my $xel_layer = $xel_inmap->findnodes("layer[\@name='$layername']")->[0];



		my @rawlayer = ();	# the layer's data as an array of arrays of gids
	 
		if (!$xel_layer) {
			print STDERR "WARNING: $layername missing!\n";
			my @zs = (0) x $width;
			push @rawlayer, (\@zs) x $height;
		} else {

	 		my $layerwidth = $xel_layer->getAttribute('width');
			my $layerheight = $xel_layer->getAttribute('height');
	 		$layerwidth == $width || die "layer $layername has a different width to map";
	 		$layerheight == $height || die "layer $layername has a different height to map";
		  
		 	my $data = $xel_layer->findvalue("data");
		 
		 	# parse map into rows of columns
		 
		 	my @lines = split /\n/, $data;
		 	my $lno = 0;
		 	foreach my $l (@lines) {
				if ($l =~ /^\s*([0-9]+(,|\s*$))+/) {
			 		my @cols = split /\s*\,\s*/, $l;
			 		scalar @cols == $layerwidth || die "line $lno of layer $layername has different width ${\scalar(@cols)} <> $layerwidth $l";
					push @rawlayer, \@cols;
			 	}
			 	$lno++;
			}
			scalar @rawlayer == $layerheight or die "Layer $layername has wrong number of rows in map data";
		}

		# remap the raw layer to tileset pointer, tileset index

		my @maplayer = map { 
			my @x = map {
				# for each gid find a tileset 
				my $gid = $_;
				if (!$gid) {
					{ 
						gid => 0, 
						tsid => -1, 
						ts => undef
					};
				} else {
					my @tscs = grep { $gid >= $_->{firstgid} && $gid <= $_->{lastgid} } @tsmap;
					scalar @tscs == 1 or die "gid $gid out of range!";
					{ 
						gid => $gid, 
						tsid => $gid - $tscs[0]->{firstgid}, 
						ts => $tscs[0]->{tileset}
					};
				}
			} @$_;
			@x;
		} @rawlayer;

		push @maplayers, \@maplayer;

	}

	

	return {
		props => \%mapproperties,
		cinsts => $cinsts,
		objects => \%objects,
		width => $width,
		height => $height,
		layers => \@maplayers		# a flat array of tiles in col, row order
	};

}

sub mapref {
	my ($map, $dir) = @_;

	my $ref = $map->{props}->{"map-$dir"};

	if ($ref) {
		return "\&${ref}_def";
	} else {
		return "NULL";
	}
}

# reads in a tileset (or finds a cached one) and returns
sub get_tileset {
	my ($xel_ts, $indir) = @_;

	#is this a "source" or embedded type?
	my $source = $xel_ts->getAttribute("source");

	if ($source) {
		$source = catfile($indir, $source);

		my ($basename, $directory, $ext) = fileparse($source);

		my ($ts) = grep { $_->{key} eq $source} @tilesets;

		if ($ts) {
			return $ts;
		} else {
			my $dom_ts = XML::LibXML->new->parse_file($source) or die "Error parsing tileset \"$source\" : $!";
			my $xel_ts2 = $dom_ts->documentElement();
			$xel_ts2->localname eq "tileset" or die "External tileset \"$source\" doesn't contain a tileset : \"${xel_ts2->localname}\".";
			$ts = parse_tileset($xel_ts2, $source, $directory);
			push @tilesets, $ts;
			return $ts;
		}
	} else {
		print STDERR "WARNING: embedded tileset in map - won't be shared\n";
		my $tsk = "#EMBED#" . ++$embed;
		my $ts = parse_tileset($xel_ts, $tsk, $indir);
		push @tilesets, $ts;
		return $ts;
	}

}

sub parse_tileset {
	my ($tileset, $key, $directory) = @_;

	my %ret = ();

	$ret{key} = $key;
	$ret{name} = $tileset->getAttribute("name") // 0;
	$ret{tilesz_x} = $tileset->getAttribute("tilewidth") // 0;
	$ret{tilesz_y} = $tileset->getAttribute("tileheight") // 0;
	$ret{tile_spacing} = $tileset->getAttribute("spacing") // 0;
	$ret{tile_margin} = $tileset->getAttribute("margin") // 0;
	$ret{tile_count} = $tileset->getAttribute("tilecount") // 0;
	$ret{tile_columns} = $tileset->getAttribute("columns") // 0;
	
	$ret{tilesz_x} && $ret{tilesz_y} && $ret{tile_count} && $ret{tile_columns} || die "Cannot get tile sizes, count or columns : $tileset";
	
	my ($xel_img) = $tileset->findnodes("image");

	$xel_img or die "Missing image element";


	my $img_src = $xel_img->getAttribute("source");

	if (!File::Spec->file_name_is_absolute($img_src)) {
		$img_src = File::Spec->rel2abs(File::Spec->canonpath(catfile($directory, $img_src)));	
	}

	$ret{image} = $img_src;

	my %tileproperties = ();
	foreach my $tile ($tileset->findnodes("tile")) {
		my $tile_id = $tile->getAttribute("id");
		my %props = ();
		foreach my $prop ($tile->findnodes("properties/property"))
		{
			$props{$prop->getAttribute("name")} = $prop->getAttribute("value");
		}
		$tileproperties{$tile_id} = \%props;
	}

	$ret{props} = \%tileproperties;

	if ($tilesz_x == -1) {
		$tilesz_x = $ret{tilesz_x};
		$tilesz_y = $ret{tilesz_y};
	} else {
		$tilesz_x == $ret{tilesz_x} and $tilesz_y == $ret{tilesz_y} or die "Mismatched tilesizes all must be $tilesz_x x $tilesz_y";
	}

	return \%ret;
}


#read in a pallette document and return as a palette element reference
sub read_palette {

	my ($fn_pal) = @_;

	my $dom_pal = XML::LibXML->new->parse_file($fn_pal) or die "Error parsing palette \"$fn_pal\" : $!";

	my $xel_ret = $dom_pal->documentElement;

	$xel_ret->localname eq "palette" or die "Unexpected element name \"${ \$xel_ret->localname} \" - exepecting \"palette\"";

	return $xel_ret;
}