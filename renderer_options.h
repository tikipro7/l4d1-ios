// Metal renderer options Left 4 Dead uses on every host.
#pragma once

#include <cstdlib>
#include <string>

namespace l4d1 {

// Where the app's Background shader compilation switch starts. Off is what the next paragraph
// describes. On builds a shader that is not in the store behind the game: fewer pauses, but until
// it is ready a draw may still wait, be left out or go through a stand-in.
inline constexpr bool kBackgroundByDefault = false;

// Every new shader is compiled before its first draw, so no draw is skipped or drawn through
// the vertex-only placeholder while its shader builds (Battlefield 4 and FIFA Street showed black
// flashes and wrong colours that way); the cost is one pause the first time a shader is seen.
//
// Everything already in the shader store (recorded on the Mac and on phones, shipped in the app
// as local/shader-store) is rebuilt before the first draw instead, on all the compile threads,
// behind the app's Preparing shaders screen, so recorded areas have no first-use pauses at all.
//
// Call before the app initializes, so the driver sees it; options already in REX_METAL_OPTIONS
// are kept and come after, so they can override these.
inline void ConfigureShaders(bool background = kBackgroundByDefault) {
  std::string options = "--async_shader_compilation=";
  options += background ? "true" : "false";
  options += " --metal_prebuild_stored_pipelines=true";
  if (const char* given = std::getenv("REX_METAL_OPTIONS"); given && *given) {
    options += std::string(" ") + given;
  }
  setenv("REX_METAL_OPTIONS", options.c_str(), 1);
}

}  // namespace l4d1
