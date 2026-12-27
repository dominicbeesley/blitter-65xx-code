#ifndef __MAPDEF_H__
#define __MAPDEF_H__

#include <types.h>

// mapdef is the mapdef data as stored in the maps database

struct mapdef;

#define TRIGTYPE_TELEPORT 1
#define TRIGTYPE_SET      2
#define TRIGTYPE_UNSET    3

/* Change this single typedef to uint16_t on 16-bit targets! */
typedef uint8_t coord_val_t;

typedef struct mapdef_coord {
	coord_val_t x;
	coord_val_t y;
} mapdef_coord_t;

typedef struct mapdef_size {
	coord_val_t w;
	coord_val_t h;
} mapdef_size_t;

typedef struct mapdef_rect {
	mapdef_coord_t topleft;
	mapdef_size_t size;
} mapdef_rect_t;

/* Common header shared by all trigger types */
typedef struct mapdef_trigger_base {
	mapdef_rect_t rect;
	BOOL collide;
	uint8_t trigger_type;
} mapdef_trigger_base_t;

/* Concrete trigger structs (no union needed!) */
typedef struct mapdef_trigger_teleport {
	mapdef_trigger_base_t base;
	const struct mapdef *map;
	mapdef_coord_t dest;
} mapdef_trigger_teleport_t;

typedef struct mapdef_trigger_flag {
	mapdef_trigger_base_t base;
	uint16_t flag;
} mapdef_trigger_flag_t;

typedef struct mapdef_patch {
	mapdef_rect_t rect;
	uint16_t flag;
} mapdef_patch_t;

typedef struct mapdef {
	uint16_t binary_offs;
	mapdef_size_t size;
	const struct mapdef *north;
	const struct mapdef *south;
	const struct mapdef *east;
	const struct mapdef *west;
	const mapdef_trigger_base_t * const *triggers; /* Array of pointers to base */
	const mapdef_patch_t * const *patches;
} mapdef_t;

#endif

