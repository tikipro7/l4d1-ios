# Windowed macOS build of the translated game. stage.py copies this file and main.cpp into the
# staging directory, next to the manifest and generated code, and that directory is the source tree.

cmake_minimum_required(VERSION 3.25)
project(l4d1 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 23)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

find_package(rexglue 0.13.1 REQUIRED CONFIG)
rexglue_project(l4d1 OUTPUT_DIR generated/default)
# Hooks replacing functions in the tier0 and engine modules' generated code (game-fixes/).
target_sources(l4d1_tier0_360 PRIVATE src/tier0_fixes.cpp)
target_sources(l4d1_engine_360 PRIVATE src/engine_fixes.cpp)
target_include_directories(l4d1_tier0_360 PRIVATE src)
target_include_directories(l4d1_engine_360 PRIVATE src)

add_executable(l4d1 src/main.cpp src/input_script.cpp)
rexglue_setup_target(l4d1)
# input_script.cpp drives a virtual SDL gamepad; SDL3 comes with the SDK.
target_link_libraries(l4d1 PRIVATE "${rexglue_DIR}/../../libSDL3.dylib")
