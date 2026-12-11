#pragma once

#include <stdint.h>

/* SNES virtual-pad direction bits used by the iOS touch/controller bridge. */
enum {
  SMW_IOS_INPUT_UP = 1u << 4,
  SMW_IOS_INPUT_DOWN = 1u << 5,
  SMW_IOS_INPUT_LEFT = 1u << 6,
  SMW_IOS_INPUT_RIGHT = 1u << 7
};

/* Merge the extended gamepad's left stick into an existing D-pad/button mask.
 * Positive Y is up in GameController. The 0.45 threshold filters stick drift. */
static inline uint16_t SmwIOSMergeStickDirections(uint16_t mask,
                                                   float x, float y) {
  if (y > 0.45f) mask |= SMW_IOS_INPUT_UP;
  if (y < -0.45f) mask |= SMW_IOS_INPUT_DOWN;
  if (x < -0.45f) mask |= SMW_IOS_INPUT_LEFT;
  if (x > 0.45f) mask |= SMW_IOS_INPUT_RIGHT;
  return mask;
}
