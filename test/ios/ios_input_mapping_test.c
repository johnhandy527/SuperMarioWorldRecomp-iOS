#include "smw_ios_input.h"

#include <assert.h>
#include <stdint.h>
#include <stdio.h>

int main(void) {
  const uint16_t buttons = (uint16_t)(1u << 8); /* A stays held. */
  assert(SmwIOSMergeStickDirections(buttons, 0.0f, 0.0f) == buttons);
  assert(SmwIOSMergeStickDirections(buttons, 0.44f, 0.0f) == buttons);
  assert(SmwIOSMergeStickDirections(buttons, 0.0f, 0.45f) == buttons);
  assert(SmwIOSMergeStickDirections(buttons, 0.46f, 0.0f) ==
         (uint16_t)(buttons | SMW_IOS_INPUT_RIGHT));
  assert(SmwIOSMergeStickDirections(buttons, -0.8f, 0.0f) ==
         (uint16_t)(buttons | SMW_IOS_INPUT_LEFT));
  assert(SmwIOSMergeStickDirections(buttons, 0.0f, 0.9f) ==
         (uint16_t)(buttons | SMW_IOS_INPUT_UP));
  assert(SmwIOSMergeStickDirections(buttons, 0.0f, -0.9f) ==
         (uint16_t)(buttons | SMW_IOS_INPUT_DOWN));
  assert(SmwIOSMergeStickDirections(buttons, 0.8f, 0.8f) ==
         (uint16_t)(buttons | SMW_IOS_INPUT_RIGHT | SMW_IOS_INPUT_UP));
  puts("iOS input mapping: dead zone, four directions, diagonals and button preservation passed");
  return 0;
}
