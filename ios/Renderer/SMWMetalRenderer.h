#pragma once
#include <stddef.h>
#ifdef __OBJC__
@class CAMetalLayer;
#endif
#ifdef __cplusplus
extern "C" {
#endif
/* The UIKit host installs its CAMetalLayer once after view creation. */
void smw_ios_metal_renderer_set_layer(void *metal_layer);
/* Uploads one completed BGRA frame and presents it. Safe to call on main. */
void smw_ios_metal_renderer_present(const unsigned char *pixels,
                                    int width, int height, size_t pitch);
/* Pixel-space positions use the ghost player's feet-center anchor. A count of 0 hides both ghosts. */
void smw_ios_metal_renderer_set_ghosts(int x1, int y1, int x2, int y2, int player_count);
void smw_ios_metal_renderer_set_staff_ghost_style(int is_staff);
void smw_ios_metal_renderer_shutdown(void);
#ifdef __cplusplus
}
#endif
