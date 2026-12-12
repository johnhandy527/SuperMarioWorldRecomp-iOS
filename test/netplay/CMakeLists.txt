cmake_minimum_required(VERSION 3.24)
project(SmwPortableNetworkingTests LANGUAGES C)

set(CMAKE_RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}")
add_subdirectory(../../snesrecomp/lib/recomp-net recomp-net)
# Use the patched copy for this test only. The library and the other tests
# still build directly from the pinned checkout.
set_property(TARGET rb_driver_test PROPERTY SOURCES "${CMAKE_BINARY_DIR}/rb_driver_test.c")
