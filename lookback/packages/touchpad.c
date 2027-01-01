// An on-screen touchpad along the bottom of the screen, for moving the cursor precisely by touch. Its argument is
// its height. It reserves no space, as it covers the on-screen keyboard, which does.
//
//   one finger              move the cursor; slower is more precise
//   tap                     left click
//   tap, then hold and move drag
//   two fingers             scroll
//   tap with two fingers    right click
//   press and hold          right button, until the finger lifts
//
// A new touch outside a program closes its menus. A menu from press and hold stays open, because the finger
// that opened it is still down: slide to an entry and lift to choose it.
#define _GNU_SOURCE // memfd_create
#include <cairo.h>
#include <linux/input-event-codes.h>
#include <math.h>
#include <poll.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>
#include <wayland-client.h>

#include "wlr-layer-shell-unstable-v1-client-protocol.h"
#include "wlr-virtual-pointer-unstable-v1-client-protocol.h"

// Logical pixels
enum { MARGIN = 8, BUTTON_HEIGHT = 56 };
static const double JITTER = 3;   // a finger that is still moves less than this
static const double TAP_MOVE = 10; // and a tap less than this
// Milliseconds
enum { TAP_TIME = 220, DRAG_WAIT = 180, HOLD_TIME = 450 };

enum zone { PAD, LEFT, RIGHT };
struct finger {
  bool down;
  int32_t id;
  enum zone zone;
  double startX, startY, x, y;
  uint32_t time;
};

static struct wl_compositor* compositor;
static struct wl_shm* shm;
static struct wl_seat* seat;
static struct wl_touch* touch;
static struct zwlr_layer_shell_v1* layerShell;
static struct zwlr_virtual_pointer_manager_v1* pointerManager;
static struct zwlr_virtual_pointer_v1* pointer;
static struct wl_surface* surface;
static int32_t scale = 1;
static uint32_t width, height;
static volatile sig_atomic_t running = 1;

static struct finger fingers[10];
static int onPad, mostOnPad;
static bool moved, scrolling, dragging, rightHeld;
static uint32_t gestureStart;
static double speed;
static int64_t holdAt, releaseAt; // when to act, or 0
static bool pressed[3];           // by zone, for drawing

static int64_t now(void) {
  struct timespec time;
  clock_gettime(CLOCK_MONOTONIC, &time);
  return time.tv_sec * 1000LL + time.tv_nsec / 1000000;
}

static void button(uint32_t code, bool down) {
  zwlr_virtual_pointer_v1_button(
      pointer, (uint32_t)now(), code, down ? WL_POINTER_BUTTON_STATE_PRESSED : WL_POINTER_BUTTON_STATE_RELEASED);
  zwlr_virtual_pointer_v1_frame(pointer);
}

// ---- Drawing ----

static void onBufferRelease(void* data, struct wl_buffer* buffer) {
  (void)data;
  wl_buffer_destroy(buffer);
}
static const struct wl_buffer_listener bufferListener = {.release = onBufferRelease};

static double buttonTop(void) { return height - MARGIN - BUTTON_HEIGHT; }

static void drawZone(cairo_t* cairo, double x, double y, double w, double h, bool lit) {
  cairo_rectangle(cairo, x, y, w, h);
  if (lit) {
    cairo_set_source_rgb(cairo, 0.24, 0.29, 0.38);
  } else {
    cairo_set_source_rgb(cairo, 0.12, 0.14, 0.18);
  }
  cairo_fill(cairo);
}

static void draw(void) {
  if (width == 0) {
    return;
  }
  const int pixelWidth = width * scale, pixelHeight = height * scale, stride = pixelWidth * 4;
  const size_t size = (size_t)stride * pixelHeight;
  const int fd = memfd_create("touchpad", MFD_CLOEXEC);
  if (fd < 0 || ftruncate(fd, size) < 0) {
    perror("touchpad: buffer");
    running = 0;
    return;
  }
  void* pixels = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
  if (pixels == MAP_FAILED) {
    perror("touchpad: buffer");
    close(fd);
    running = 0;
    return;
  }
  struct wl_shm_pool* pool = wl_shm_create_pool(shm, fd, size);
  struct wl_buffer* buffer = wl_shm_pool_create_buffer(pool, 0, pixelWidth, pixelHeight, stride, WL_SHM_FORMAT_XRGB8888);
  wl_buffer_add_listener(buffer, &bufferListener, NULL);
  wl_shm_pool_destroy(pool);
  close(fd);

  cairo_surface_t* image = cairo_image_surface_create_for_data(pixels, CAIRO_FORMAT_RGB24, pixelWidth, pixelHeight, stride);
  cairo_t* cairo = cairo_create(image);
  cairo_scale(cairo, scale, scale);
  cairo_set_source_rgb(cairo, 0.047, 0.055, 0.078);
  cairo_paint(cairo);
  const double half = (width - 3.0 * MARGIN) / 2;
  drawZone(cairo, MARGIN, MARGIN, width - 2 * MARGIN, buttonTop() - 2 * MARGIN, pressed[PAD]);
  drawZone(cairo, MARGIN, buttonTop(), half, BUTTON_HEIGHT, pressed[LEFT]);
  drawZone(cairo, 2 * MARGIN + half, buttonTop(), half, BUTTON_HEIGHT, pressed[RIGHT]);
  cairo_destroy(cairo);
  cairo_surface_destroy(image);
  munmap(pixels, size);

  wl_surface_set_buffer_scale(surface, scale);
  wl_surface_attach(surface, buffer, 0, 0);
  wl_surface_damage_buffer(surface, 0, 0, pixelWidth, pixelHeight);
  wl_surface_commit(surface);
}

static void light(enum zone zone, bool lit) {
  if (pressed[zone] != lit) {
    pressed[zone] = lit;
    draw();
  }
}

// ---- Gestures ----

static void releaseTap(void) {
  if (releaseAt != 0) {
    releaseAt = 0;
    button(BTN_LEFT, false);
  }
}

static void endGesture(uint32_t time, bool cancelled) {
  const bool tap = !cancelled && !moved && time - gestureStart < TAP_TIME;
  holdAt = 0;
  if (scrolling) {
    zwlr_virtual_pointer_v1_axis_source(pointer, WL_POINTER_AXIS_SOURCE_FINGER);
    zwlr_virtual_pointer_v1_axis_stop(pointer, time, WL_POINTER_AXIS_VERTICAL_SCROLL);
    zwlr_virtual_pointer_v1_axis_stop(pointer, time, WL_POINTER_AXIS_HORIZONTAL_SCROLL);
    zwlr_virtual_pointer_v1_frame(pointer);
  }
  if (rightHeld) {
    button(BTN_RIGHT, false);
    light(PAD, false);
  } else if (dragging) {
    button(BTN_LEFT, false);
    if (tap) { // the second tap of a double click
      button(BTN_LEFT, true);
      button(BTN_LEFT, false);
    }
  } else if (tap && mostOnPad == 1) {
    // The release waits, because another touch turns this into a drag.
    button(BTN_LEFT, true);
    releaseAt = now() + DRAG_WAIT;
  } else if (tap && mostOnPad == 2) {
    button(BTN_RIGHT, true);
    button(BTN_RIGHT, false);
  }
  scrolling = rightHeld = dragging = false;
}

static struct finger* findFinger(int32_t id) {
  for (size_t index = 0; index < sizeof fingers / sizeof *fingers; index++) {
    if (fingers[index].down && fingers[index].id == id) {
      return &fingers[index];
    }
  }
  return NULL;
}

static void onDown(void* data, struct wl_touch* source, uint32_t serial, uint32_t time, struct wl_surface* target,
                   int32_t id, wl_fixed_t fixedX, wl_fixed_t fixedY) {
  (void)data, (void)source, (void)serial, (void)target;
  struct finger* finger = NULL;
  for (size_t index = 0; index < sizeof fingers / sizeof *fingers && finger == NULL; index++) {
    if (!fingers[index].down) {
      finger = &fingers[index];
    }
  }
  if (finger == NULL) {
    return;
  }
  const double x = wl_fixed_to_double(fixedX), y = wl_fixed_to_double(fixedY);
  const enum zone zone = y < buttonTop() - MARGIN / 2.0 ? PAD : x < width / 2.0 ? LEFT : RIGHT;
  *finger = (struct finger){.down = true, .id = id, .zone = zone, .startX = x, .startY = y, .x = x, .y = y, .time = time};

  if (zone != PAD) {
    releaseTap();
    button(zone == LEFT ? BTN_LEFT : BTN_RIGHT, true);
    light(zone, true);
    holdAt = 0; // the finger on the pad is dragging, however still it is
    return;
  }
  onPad++;
  if (onPad == 1) {
    mostOnPad = 1;
    moved = false;
    speed = 0;
    gestureStart = time;
    dragging = releaseAt != 0;
    releaseAt = 0;
    holdAt = dragging || pressed[LEFT] || pressed[RIGHT] ? 0 : now() + HOLD_TIME;
  } else {
    if (onPad > mostOnPad) {
      mostOnPad = onPad;
    }
    holdAt = 0;
  }
}

static void onUp(void* data, struct wl_touch* source, uint32_t serial, uint32_t time, int32_t id) {
  (void)data, (void)source, (void)serial;
  struct finger* finger = findFinger(id);
  if (finger == NULL) {
    return;
  }
  finger->down = false;
  if (finger->zone != PAD) {
    button(finger->zone == LEFT ? BTN_LEFT : BTN_RIGHT, false);
    light(finger->zone, false);
  } else if (--onPad == 0) {
    endGesture(time, false);
  }
}

static void onMotion(void* data, struct wl_touch* source, uint32_t time, int32_t id, wl_fixed_t fixedX, wl_fixed_t fixedY) {
  (void)data, (void)source;
  struct finger* finger = findFinger(id);
  if (finger == NULL || finger->zone != PAD) {
    return;
  }
  const double x = wl_fixed_to_double(fixedX), y = wl_fixed_to_double(fixedY);
  const double dx = x - finger->x, dy = y - finger->y;
  const double distance = hypot(x - finger->startX, y - finger->startY);
  const double elapsed = time > finger->time ? time - finger->time : 1;
  finger->x = x;
  finger->y = y;
  finger->time = time;
  if (distance > TAP_MOVE) {
    moved = true;
    if (!rightHeld) {
      holdAt = 0;
    }
  }
  if (!moved && distance < JITTER) {
    return;
  }

  if (onPad == 2 && !dragging && !rightHeld) {
    // Each finger brings half of the movement. The content follows the fingers.
    scrolling = true;
    zwlr_virtual_pointer_v1_axis_source(pointer, WL_POINTER_AXIS_SOURCE_FINGER);
    zwlr_virtual_pointer_v1_axis(pointer, time, WL_POINTER_AXIS_VERTICAL_SCROLL, wl_fixed_from_double(-dy / 2));
    zwlr_virtual_pointer_v1_axis(pointer, time, WL_POINTER_AXIS_HORIZONTAL_SCROLL, wl_fixed_from_double(-dx / 2));
    zwlr_virtual_pointer_v1_frame(pointer);
  } else if (onPad == 1 && !scrolling) {
    speed += (hypot(dx, dy) / elapsed - speed) * 0.4;
    const double gain = fmin(0.6 + 1.2 * speed, 3);
    zwlr_virtual_pointer_v1_motion(pointer, time, wl_fixed_from_double(dx * gain), wl_fixed_from_double(dy * gain));
    zwlr_virtual_pointer_v1_frame(pointer);
  }
}

static void releaseAll(void) {
  releaseTap();
  if (onPad > 0) {
    endGesture(0, true);
  }
  for (enum zone zone = LEFT; zone <= RIGHT; zone++) {
    if (pressed[zone]) {
      button(zone == LEFT ? BTN_LEFT : BTN_RIGHT, false);
      light(zone, false);
    }
  }
  memset(fingers, 0, sizeof fingers);
  onPad = 0;
}

static void onCancel(void* data, struct wl_touch* source) {
  (void)data, (void)source;
  releaseAll();
}

static void onFrame(void* data, struct wl_touch* source) { (void)data, (void)source; }

static const struct wl_touch_listener touchListener = {
    .down = onDown, .up = onUp, .motion = onMotion, .frame = onFrame, .cancel = onCancel};

// Does what is due, and returns how long to wait for the rest, for poll().
static int runTimers(void) {
  const int64_t time = now();
  if (releaseAt != 0 && time >= releaseAt) {
    releaseTap();
  }
  if (holdAt != 0 && time >= holdAt) {
    holdAt = 0;
    rightHeld = true;
    button(BTN_RIGHT, true);
    light(PAD, true);
  }
  int64_t next = releaseAt != 0 ? releaseAt : holdAt;
  if (holdAt != 0 && holdAt < next) {
    next = holdAt;
  }
  return next == 0 ? -1 : (int)(next - time);
}

// ---- Wayland ----

static void onCapabilities(void* data, struct wl_seat* source, uint32_t capabilities) {
  (void)data;
  if ((capabilities & WL_SEAT_CAPABILITY_TOUCH) != 0 && touch == NULL) {
    touch = wl_seat_get_touch(source);
    wl_touch_add_listener(touch, &touchListener, NULL);
  }
}
static const struct wl_seat_listener seatListener = {.capabilities = onCapabilities};

static void onScale(void* data, struct wl_output* output, int32_t factor) {
  (void)data, (void)output;
  scale = factor;
}
static void onGeometry(void* data, struct wl_output* output, int32_t x, int32_t y, int32_t physicalWidth,
                       int32_t physicalHeight, int32_t subpixel, const char* make, const char* model, int32_t transform) {
  (void)data, (void)output, (void)x, (void)y, (void)physicalWidth, (void)physicalHeight, (void)subpixel, (void)make,
      (void)model, (void)transform;
}
static void onMode(void* data, struct wl_output* output, uint32_t flags, int32_t w, int32_t h, int32_t refresh) {
  (void)data, (void)output, (void)flags, (void)w, (void)h, (void)refresh;
}
static void onOutputDone(void* data, struct wl_output* output) {
  (void)data, (void)output;
  draw();
}
static const struct wl_output_listener outputListener = {
    .geometry = onGeometry, .mode = onMode, .done = onOutputDone, .scale = onScale};

static void onConfigure(void* data, struct zwlr_layer_surface_v1* layer, uint32_t serial, uint32_t w, uint32_t h) {
  (void)data;
  width = w;
  height = h;
  zwlr_layer_surface_v1_ack_configure(layer, serial);
  draw();
}
static void onClosed(void* data, struct zwlr_layer_surface_v1* layer) {
  (void)data, (void)layer;
  running = 0;
}
static const struct zwlr_layer_surface_v1_listener layerListener = {.configure = onConfigure, .closed = onClosed};

static void onGlobal(void* data, struct wl_registry* registry, uint32_t name, const char* interface, uint32_t version) {
  (void)data, (void)version;
  if (strcmp(interface, wl_compositor_interface.name) == 0) {
    compositor = wl_registry_bind(registry, name, &wl_compositor_interface, 4);
  } else if (strcmp(interface, wl_shm_interface.name) == 0) {
    shm = wl_registry_bind(registry, name, &wl_shm_interface, 1);
  } else if (strcmp(interface, wl_seat_interface.name) == 0 && seat == NULL) {
    seat = wl_registry_bind(registry, name, &wl_seat_interface, 1);
    wl_seat_add_listener(seat, &seatListener, NULL);
  } else if (strcmp(interface, wl_output_interface.name) == 0) {
    wl_output_add_listener(wl_registry_bind(registry, name, &wl_output_interface, 2), &outputListener, NULL);
  } else if (strcmp(interface, zwlr_layer_shell_v1_interface.name) == 0) {
    layerShell = wl_registry_bind(registry, name, &zwlr_layer_shell_v1_interface, 1);
  } else if (strcmp(interface, zwlr_virtual_pointer_manager_v1_interface.name) == 0) {
    pointerManager = wl_registry_bind(registry, name, &zwlr_virtual_pointer_manager_v1_interface, 1);
  }
}
static void onGlobalRemove(void* data, struct wl_registry* registry, uint32_t name) {
  (void)data, (void)registry, (void)name;
}
static const struct wl_registry_listener registryListener = {.global = onGlobal, .global_remove = onGlobalRemove};

static void onSignal(int number) {
  (void)number;
  running = 0;
}

int main(int count, char** arguments) {
  const int requested = count == 2 ? atoi(arguments[1]) : 0;
  if (requested < 3 * MARGIN + 2 * BUTTON_HEIGHT) {
    fputs("usage: touchpad-panel <height>\n", stderr);
    return 2;
  }
  struct wl_display* display = wl_display_connect(NULL);
  if (display == NULL) {
    fputs("touchpad: no Wayland display\n", stderr);
    return 1;
  }
  wl_registry_add_listener(wl_display_get_registry(display), &registryListener, NULL);
  wl_display_roundtrip(display);
  if (compositor == NULL || shm == NULL || seat == NULL || layerShell == NULL || pointerManager == NULL) {
    fputs("touchpad: the compositor lacks a protocol that this needs\n", stderr);
    return 1;
  }
  wl_display_roundtrip(display); // for the scale and the seat's capabilities

  struct sigaction action = {.sa_handler = onSignal};
  sigaction(SIGTERM, &action, NULL);
  sigaction(SIGINT, &action, NULL);

  pointer = zwlr_virtual_pointer_manager_v1_create_virtual_pointer(pointerManager, seat);
  surface = wl_compositor_create_surface(compositor);
  struct zwlr_layer_surface_v1* layer =
      zwlr_layer_shell_v1_get_layer_surface(layerShell, surface, NULL, ZWLR_LAYER_SHELL_V1_LAYER_OVERLAY, "touchpad");
  zwlr_layer_surface_v1_add_listener(layer, &layerListener, NULL);
  zwlr_layer_surface_v1_set_anchor(layer, ZWLR_LAYER_SURFACE_V1_ANCHOR_BOTTOM | ZWLR_LAYER_SURFACE_V1_ANCHOR_LEFT
                                              | ZWLR_LAYER_SURFACE_V1_ANCHOR_RIGHT);
  zwlr_layer_surface_v1_set_size(layer, 0, requested);
  zwlr_layer_surface_v1_set_exclusive_zone(layer, -1);
  wl_surface_commit(surface);

  while (running) {
    const int timeout = runTimers();
    while (wl_display_prepare_read(display) != 0) {
      wl_display_dispatch_pending(display);
    }
    wl_display_flush(display);
    struct pollfd poller = {.fd = wl_display_get_fd(display), .events = POLLIN};
    if (poll(&poller, 1, timeout) > 0) {
      if (wl_display_read_events(display) < 0) {
        return 1;
      }
    } else {
      wl_display_cancel_read(display);
    }
    if (wl_display_dispatch_pending(display) < 0) {
      return 1;
    }
  }
  // A button that stays down would outlive this program.
  releaseAll();
  wl_display_roundtrip(display);
  return 0;
}
