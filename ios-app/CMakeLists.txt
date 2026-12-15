cmake_minimum_required(VERSION 3.25)

project(l4d1_ios LANGUAGES CXX OBJCXX)
add_subdirectory(../ios-cpu ios-cpu)

set(REXGLUE_IOS_SOURCE "" CACHE PATH "Patched ReXGlue 0.13.1 source tree")
set(REXGLUE_IOS_LIB_DIR "${REXGLUE_IOS_SOURCE}/out/ios-arm64"
    CACHE PATH "Directory containing the Release iOS runtime libraries")
set(L4D1_BUNDLE_IDENTIFIER "org.l4d1recomp.ios"
    CACHE STRING "Bundle identifier for the local Left 4 Dead build")

set(L4D1_APP_ICON_ASSETS "${CMAKE_CURRENT_SOURCE_DIR}/../local/AppIcon.xcassets"
    CACHE PATH "Optional local asset catalog containing AppIcon")
if (IS_DIRECTORY "${L4D1_APP_ICON_ASSETS}/AppIcon.appiconset")
  set(l4d1_icon_info [=[
    <key>CFBundleIcons</key>
    <dict>
        <key>CFBundlePrimaryIcon</key>
        <dict>
            <key>CFBundleIconName</key>
            <string>AppIcon</string>
            <key>CFBundleIconFiles</key>
            <array><string>AppIcon60x60</string></array>
        </dict>
    </dict>
    <key>CFBundleIcons~ipad</key>
    <dict>
        <key>CFBundlePrimaryIcon</key>
        <dict>
            <key>CFBundleIconName</key>
            <string>AppIcon</string>
            <key>CFBundleIconFiles</key>
            <array><string>AppIcon60x60</string><string>AppIcon76x76</string></array>
        </dict>
    </dict>
]=])
endif()

if (NOT EXISTS "${REXGLUE_IOS_SOURCE}/thirdparty/sdl3/include/SDL3/SDL_main.h")
  message(FATAL_ERROR "Set REXGLUE_IOS_SOURCE to the patched ReXGlue checkout with submodules")
endif ()

add_executable(l4d1 MACOSX_BUNDLE main.mm game_overlay.mm game_settings.mm guest_hooks.mm
  shader_store_sharing.mm)
set_target_properties(l4d1 PROPERTIES
  MACOSX_BUNDLE_INFO_PLIST "${CMAKE_CURRENT_SOURCE_DIR}/Info.plist.in"
  MACOSX_BUNDLE_GUI_IDENTIFIER "${L4D1_BUNDLE_IDENTIFIER}"
  OBJCXX_STANDARD 23 OBJCXX_STANDARD_REQUIRED ON OBJCXX_EXTENSIONS OFF
  XCODE_ATTRIBUTE_CODE_SIGN_ENTITLEMENTS "${CMAKE_CURRENT_SOURCE_DIR}/App.entitlements"
  BUILD_WITH_INSTALL_RPATH ON INSTALL_RPATH "@executable_path/Frameworks")
target_include_directories(l4d1 PRIVATE
  "${REXGLUE_IOS_SOURCE}/include" "${REXGLUE_SDK}/include" "${L4D1_GENERATED_DIR}"
  "${CMAKE_CURRENT_SOURCE_DIR}/.."
  "${REXGLUE_IOS_SOURCE}/thirdparty/sdl3/include")
target_compile_definitions(l4d1 PRIVATE REX_PHYSICAL_OFFSET_IN_CODE=1)
option(L4D1_LIVECONTAINER "Build for running as a LiveContainer guest app" OFF)
if (L4D1_LIVECONTAINER)
  # SDL_MAIN_HANDLED must be defined before main.mm includes SDL_main.h so the
  # executable keeps its own main (see L4d1Main in main.mm).
  target_compile_definitions(l4d1 PRIVATE L4D1_LIVECONTAINER=1 SDL_MAIN_HANDLED=1)
endif ()
target_compile_options(l4d1 PRIVATE -fexperimental-library -fno-char8_t -fobjc-arc)
target_link_libraries(l4d1 PRIVATE l4d1_ios_cpu
  "-framework Foundation" "-framework UIKit" "-framework CoreGraphics"
  "-framework UniformTypeIdentifiers")

set(linked_libraries rexbase rexppc rexapp rexkernel rexxam rexxbdm SDL3.0 rexgpu-xenos-vulkan)
set(runtime_modules rexfilesystem rexhid rexapu rexui rexgpu rexapu-sdl3
    rexhid-sdl3 rexui-sdl3)
set(bundled_libraries)
foreach (name IN LISTS linked_libraries runtime_modules)
  set(library "${REXGLUE_IOS_LIB_DIR}/lib${name}.dylib")
  if (NOT EXISTS "${library}")
    message(FATAL_ERROR "Missing iOS runtime library ${library}")
  endif ()
  list(APPEND bundled_libraries "${library}")
  if (name IN_LIST linked_libraries)
    target_link_libraries(l4d1 PRIVATE "${library}")
  endif ()
endforeach ()

add_library(l4d1_remoteio SHARED remoteio.mm)
set_target_properties(l4d1_remoteio PROPERTIES
  OUTPUT_NAME rexapu-remoteio
  BUILD_WITH_INSTALL_RPATH ON INSTALL_RPATH "@loader_path"
  OBJCXX_STANDARD 23 OBJCXX_STANDARD_REQUIRED ON OBJCXX_EXTENSIONS OFF)
target_include_directories(l4d1_remoteio PRIVATE "${REXGLUE_SDK}/include")
target_compile_options(l4d1_remoteio PRIVATE -fexperimental-library -fno-char8_t -fobjc-arc)
target_link_libraries(l4d1_remoteio PRIVATE
  "${REXGLUE_IOS_LIB_DIR}/librexbase.dylib" objc
  "-framework Foundation" "-framework AVFoundation" "-framework AudioToolbox")
add_dependencies(l4d1 l4d1_remoteio)

# The Source engine DLLs the launcher loads (bin\*_360.dll and left4dead\bin\*_360.dll), each as
# its own library next to the runtime, named as the Mac build names them (l4d1_<name>_360).
include("${REXGLUE_SDK}/lib/cmake/rexglue/rexglue_recomp_options.cmake")
rexglue_recomp_options(module_options module_optimized)
cmake_path(GET L4D1_GENERATED_DIR PARENT_PATH generated_root)
# ReXGlue 0.13.1 leaves mtfsfi/mtvscr unimplemented in the generated modules;
# the engine FPU setup hits mtfsfi at startup and aborts. Implement both in
# the generated sources before compiling them (idempotent, fails loudly on
# operand forms it does not know).
find_program(L4D1_PYTHON3 python3 REQUIRED)
execute_process(
  COMMAND "${L4D1_PYTHON3}" "${CMAKE_CURRENT_SOURCE_DIR}/../tools/patch_ppc_status_ops.py"
          "${generated_root}"
  RESULT_VARIABLE patch_result
  OUTPUT_VARIABLE patch_output
  ERROR_VARIABLE patch_error)
message(STATUS "${patch_output}")
if (NOT patch_result EQUAL 0)
  message(FATAL_ERROR "patch_ppc_status_ops.py failed: ${patch_error}")
endif ()
set(module_folders
  appinstaller datacache engine filesystem_stdio gameui inputsystem launcher materialsystem scenefilecache
  shaderapidx9 soundemittersystem stdshader_dx9 studiorender tier0 vgui2 vguimatsurface vphysics
  vstdlib client server)
foreach (folder IN LISTS module_folders)
  set(target "l4d1_${folder}_360")
  include("${generated_root}/${folder}/sources.cmake")
  add_library(${target} SHARED ${GENERATED_SOURCES})
  set_target_properties(${target} PROPERTIES
    CXX_STANDARD 23 CXX_STANDARD_REQUIRED ON CXX_EXTENSIONS OFF CXX_VISIBILITY_PRESET hidden
    BUILD_WITH_INSTALL_RPATH ON INSTALL_RPATH "@loader_path")
  target_include_directories(${target} PRIVATE
    "${REXGLUE_SDK}/include" "${generated_root}/${folder}")
  target_compile_definitions(${target} PRIVATE REX_PHYSICAL_OFFSET_IN_CODE=1)
  target_compile_options(${target} PRIVATE ${module_options} -fno-char8_t -fno-strict-aliasing)
  target_precompile_headers(${target} PRIVATE
    "${generated_root}/${folder}/${GENERATED_PREFIX}_pch.h")
  foreach (name IN ITEMS rexxam rexkernel rexppc rexbase)
    target_link_libraries(${target} PRIVATE "${REXGLUE_IOS_LIB_DIR}/lib${name}.dylib")
  endforeach ()
  if (folder STREQUAL "tier0" OR folder STREQUAL "engine")
    # Hooks replacing functions in this module's generated code.
    target_sources(${target} PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/../game-fixes/${folder}_fixes.cpp")
    target_include_directories(${target} PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/../game-fixes")
  endif ()
  add_dependencies(l4d1 ${target})
  list(APPEND bundled_libraries "$<TARGET_FILE:${target}>")
endforeach ()

set(L4D1_METAL_DRIVER "" CACHE FILEPATH "librexgpu-xenos-metal.dylib built by metal-driver/build-ios.sh")
if (L4D1_METAL_DRIVER)
  if (NOT EXISTS "${L4D1_METAL_DRIVER}")
    message(FATAL_ERROR "Missing Metal driver ${L4D1_METAL_DRIVER}")
  endif ()
  list(APPEND bundled_libraries "${L4D1_METAL_DRIVER}")
endif ()
list(APPEND bundled_libraries "$<TARGET_FILE:l4d1_remoteio>")

set_property(TARGET l4d1 APPEND PROPERTY LINK_DEPENDS "${bundled_libraries}")
add_custom_command(TARGET l4d1 POST_BUILD
  COMMAND ${CMAKE_COMMAND} -E make_directory "$<TARGET_BUNDLE_DIR:l4d1>/Frameworks"
  COMMAND ${CMAKE_COMMAND} -E copy_if_different ${bundled_libraries}
          "$<TARGET_BUNDLE_DIR:l4d1>/Frameworks"
  VERBATIM)

# The shader store recorded while playing (local/shader-store, made with
# tools/merge_shader_store.py), shipped in the app and installed at launch by shader_store_seed.h.
# It holds game microcode, so it stays in the private local folder.
set(L4D1_SHADER_STORE "${CMAKE_CURRENT_SOURCE_DIR}/../local/shader-store"
    CACHE PATH "Optional folder of recorded shader store files to ship in the app")
file(GLOB store_files CONFIGURE_DEPENDS "${L4D1_SHADER_STORE}/*.xsh" "${L4D1_SHADER_STORE}/*.xpso")
if (store_files)
  set_property(TARGET l4d1 APPEND PROPERTY LINK_DEPENDS "${store_files}")
  add_custom_command(TARGET l4d1 POST_BUILD
    COMMAND ${CMAKE_COMMAND} -E make_directory "$<TARGET_BUNDLE_DIR:l4d1>/shader-store"
    COMMAND ${CMAKE_COMMAND} -E copy_if_different ${store_files}
            "$<TARGET_BUNDLE_DIR:l4d1>/shader-store"
    VERBATIM)
endif ()

if (l4d1_icon_info)
  file(GLOB_RECURSE icon_files CONFIGURE_DEPENDS "${L4D1_APP_ICON_ASSETS}/*")
  set_property(TARGET l4d1 APPEND PROPERTY LINK_DEPENDS "${icon_files}")
  add_custom_command(TARGET l4d1 POST_BUILD
    COMMAND xcrun actool --compile "$<TARGET_BUNDLE_DIR:l4d1>"
            --platform iphoneos --minimum-deployment-target "${CMAKE_OSX_DEPLOYMENT_TARGET}"
            --target-device iphone --target-device ipad --app-icon AppIcon
            --output-partial-info-plist "${CMAKE_CURRENT_BINARY_DIR}/AppIcon-info.plist"
            "${L4D1_APP_ICON_ASSETS}"
    VERBATIM)
endif()
