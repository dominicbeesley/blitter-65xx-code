#ifndef __MAPDEF_H__
#define __MAPDEF_H__

#include <types.h>

// mapdef is the mapdef data as stored in the maps database

struct mapdef;

typedef struct mapdef_object_teleport {
	uint8_t x;
	uint8_t y;
	struct mapdef *map;
	uint8_t dest_x;
	uint8_t dest_y;
} mapdef_object_teleport_t;

typedef struct mapdef_object_trigger {
	uint8_t x;
	uint8_t y;
	uint8_t w;
	uint8_t h;
	uint16_t set;
} mapdef_object_trigger_t;

typedef struct mapdef_object_patch {
	uint8_t x;
	uint8_t y;
	uint8_t w;
	uint8_t h;
	uint16_t flag;
} mapdef_object_patch_t;

typedef struct mapdef {
	uint16_t binary_offs;
	uint8_t width;
	uint8_t height;
	struct mapdef *north;
	struct mapdef *south;
	struct mapdef *east;
	struct mapdef *west;
	uint8_t teleport_count;
	mapdef_object_teleport_t *teleports;
	uint8_t trigger_count;
	mapdef_object_trigger_t *triggers;
	uint8_t patch_count;
	mapdef_object_patch_t *patches;
} mapdef_t;

#endif

