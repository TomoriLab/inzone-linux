#pragma once

#include <stdbool.h>

struct wl_display;
struct wl_compositor;
struct wl_interface;
struct wl_surface;

#ifdef __cplusplus
extern "C" {
#endif

void *inzone_blur_create(struct wl_display *display, struct wl_compositor *compositor,
                         const struct wl_interface *surface_type, const struct wl_interface *region_type,
                         void *owner, void (*repaint)(void *));
void inzone_blur_update(void *blur, struct wl_surface *surface, bool enabled);
void inzone_blur_surface_destroyed(void *blur);
void inzone_blur_destroy(void *blur);

#ifdef __cplusplus
}
#endif
