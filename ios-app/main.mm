#import "background_shaders.h"
#import <Foundation/Foundation.h>

#include <chrono>
#include <cstdint>
#include <cstdlib>
#include <filesystem>
#include <format>
#include <string>
#include <system_error>
#include <tuple>
#include <vector>

#include <rex/app/title_app.h>
#include <rex/apu/audio_system.h>
#include <rex/filesystem/file_system.h>
#include <rex/filesystem/mount.h>
#include <rex/logging/log_category.h>
#include <rex/ui/ui_system.h>

#include "l4d1_init.h"
#include "renderer_options.h"
#include "shader_store_seed.h"
#include "game_overlay.h"
#include "game_settings.h"

#include <SDL3/SDL_hints.h>
#include <SDL3/SDL_main.h>

namespace {

// What installing the shipped shader store did, logged once logging is up.
std::vector<std::string> g_shader_store_seeding;

class L4d1App final : public rex::app::TitleApp {
 public:
  L4d1App() : TitleApp("l4d1", kPPCImageConfig) {
    l4d1::ConfigureShaders(background_shaders::Enabled(l4d1::kBackgroundByDefault));
  }

 protected:
  rex::Result<void> OnTitleLaunch(rex::kernel::TitleRuntime& title) override {
    for (const std::string& line : g_shader_store_seeding) {
      REXLOG_INFO("Shader store: {}", line);
    }
    // The GOTY AppInstaller installs its content under cache:\l4dgoty and
    // the title dies when that open fails. No cache: link exists until the
    // guest mounts the utility drive itself, and that guest mount code
    // never completes against the runtime's raw Cache0/Cache1 null files
    // (reads and writes transfer 0 bytes), so cache: stayed unmounted.
    // Pre-register writable cache partitions as host folders, the way
    // Xenia's mount_cache does, before the guest starts. The installer
    // links cache: to \Device\cache1 (log 2026-12-14 16:13), so mount the
    // partitions under those exact device names and point cache: at
    // cache1: cache:\, cache1:\ and \Device\cache1\ are then one folder,
    // instead of cache: and cache1: being different folders.
    NSURL* documents = [[NSFileManager defaultManager] URLsForDirectory:NSDocumentDirectory
                                                            inDomains:NSUserDomainMask].firstObject;
    const char* path = documents.fileSystemRepresentation;
    if (!path) {
      REXLOG_ERROR("Cache partitions: no Documents directory");
      return TitleApp::OnTitleLaunch(title);
    }
    const std::filesystem::path root(path);
    auto& file_system = title.GetFileSystem();
    for (const auto& [device, folder] :
         {std::tuple{"\\Device\\cache0", "cache0"}, std::tuple{"\\Device\\cache1", "cache1"}}) {
      if (auto mounted = file_system.Mount({device, rex::filesystem::ProviderType::kHostDirectory,
                                            root / folder, rex::filesystem::MountFlags::kWritable,
                                            {}});
          !mounted) {
        REXLOG_ERROR("Cache partitions: mounting {} failed: {}", device,
                     mounted.error().message);
        return mounted;
      }
    }
    for (const auto& [link, device] :
         {std::tuple{"cache0:", "\\Device\\cache0"}, std::tuple{"cache1:", "\\Device\\cache1"},
          std::tuple{"cache:", "\\Device\\cache1"}}) {
      if (auto linked = file_system.Link(link, device); !linked) {
        REXLOG_ERROR("Cache partitions: linking {} failed: {}", link, linked.error().message);
        return linked;
      }
    }
    // The installer opens cache:\l4dgoty\left4dead\zip0.360.zip before
    // creating anything; with the folders missing that open fails with
    // path-not-found. Create them so the installer can write into them.
    // cache: is the cache1 folder now, so create them there.
    std::error_code ec;
    std::filesystem::create_directories(root / "cache1" / "l4dgoty" / "left4dead", ec);
    // With cache: resolving (log 2026-12-14 16:49: kept host cache link,
    // zip0/version probes now plain not-found), the title still dies
    // silently right after the install thread starts, before engine
    // loads: the filesystem XboxInstaller copies
    // d:\left4dead\zip0.360.zip into cache:\l4dgoty\left4dead\ and that
    // copy never completes here. Pre-seed the installed content from the
    // extracted disc in Documents/game instead, hard-linked so it costs
    // no extra space, so the installer sees it already installed and
    // skips the copy. A partial file from a failed copy is replaced when
    // its size differs from the source.
    const auto seed = [](const std::filesystem::path& source,
                         const std::filesystem::path& dest, const char* label) {
      std::error_code sec;
      if (!std::filesystem::is_regular_file(source, sec)) {
        REXLOG_INFO("Cache seed: {} source missing, installer will copy", label);
        return;
      }
      const auto source_size = std::filesystem::file_size(source, sec);
      if (sec) {
        REXLOG_ERROR("Cache seed: {} source size failed: {}", label, sec.message());
        return;
      }
      sec.clear();
      if (std::filesystem::is_regular_file(dest, sec) &&
          std::filesystem::file_size(dest, sec) == source_size && !sec) {
        REXLOG_INFO("Cache seed: {} already installed ({} bytes)", label, source_size);
        return;
      }
      sec.clear();
      std::filesystem::remove(dest, sec);
      sec.clear();
      std::filesystem::create_hard_link(source, dest, sec);
      if (sec) {
        sec.clear();
        std::filesystem::copy_file(source, dest, sec);
      }
      if (sec) {
        REXLOG_ERROR("Cache seed: {} failed: {}", label, sec.message());
      } else {
        REXLOG_INFO("Cache seed: {} seeded ({} bytes)", label, source_size);
      }
    };
    seed(root / "game" / "left4dead" / "zip0.360.zip",
         root / "cache1" / "l4dgoty" / "left4dead" / "zip0.360.zip", "zip0.360.zip");
    seed(root / "game" / "version.xtx", root / "cache1" / "l4dgoty" / "version.txt",
         "version.txt");
    REXLOG_INFO(
        "Cache partitions: cache: and cache1: -> Documents/cache1, cache0: -> Documents/cache0");
    return TitleApp::OnTitleLaunch(title);
  }
};

// The direct Metal driver when the app bundles it, otherwise Vulkan on MoltenVK. Setting
// L4D1_GPU=vulkan in the environment selects Vulkan either way.
void AppendGraphicsDriver(std::vector<std::string>& settings) {
  NSString* metal = [NSBundle.mainBundle.privateFrameworksPath
      stringByAppendingPathComponent:@"librexgpu-xenos-metal.dylib"];
  const char* choice = std::getenv("L4D1_GPU");
  const bool vulkan = choice && std::string(choice) == "vulkan";
  if (!vulkan && [NSFileManager.defaultManager fileExistsAtPath:metal]) {
    settings.emplace_back("--gpu.driver=metal");
    return;
  }
  for (const char* setting : {
           "--gpu.driver=vulkan",
           "--gpu.vulkan.async_skip_incomplete_frames=false",
           "--gpu.anisotropic_override=-1",
       }) {
    settings.emplace_back(setting);
  }
}

}  // namespace

// LiveContainer build (L4D1_LIVECONTAINER, SDL_MAIN_HANDLED): the executable
// exports its own main and hands control to SDL through SDL_RunApp, instead of
// relying on libSDL3's main setting up forward_argc/forward_argv before
// UIApplicationMain. LiveContainer dlopens the guest executable and jumps to
// its entry point inside the host process; with SDL's main living in a dylib,
// postFinishLaunch reached SDL_main with that setup disturbed and the first
// std::string appends aborted (POINTER_BEING_FREED_WAS_NOT_ALLOCATED, proven
// on the Left 4 Dead 2 LiveContainer build, which this mirrors). The normal
// build keeps SDL's main: SDL_main.h renames the wrapper below to SDL_main.
int L4d1Main(int argc, char** argv) {
#ifdef L4D1_LIVECONTAINER
  NSLog(@"L4D1-LC: main entered, argc=%d", argc);
#endif
  @autoreleasepool {
    NSURL* documents = [[NSFileManager defaultManager] URLsForDirectory:NSDocumentDirectory
                                                            inDomains:NSUserDomainMask].firstObject;
    const char* path = documents.fileSystemRepresentation;
    if (!path) {
      NSLog(@"Left 4 Dead could not find the app's Documents directory.");
      return 1;
    }

    const std::string root(path);
    // Prefer an extracted disc in Documents/game; fall back to the ISO.
    const std::string folder = root + "/game";
    NSString* folder_xex =
        [NSString stringWithUTF8String:(folder + "/default.xex").c_str()];
    const bool has_folder =
        [NSFileManager.defaultManager fileExistsAtPath:folder_xex];
    const std::string game_root =
        has_folder ? folder : root + "/Left 4 Dead.iso";
    std::vector<std::string> settings{
        "--app.root=" + root,
        "--title.game_root=" + game_root,
        "--ui.sdl.high_pixel_density=false",
        "--apu.driver=remoteio",
        "--hid.shared_pads=true",
        // XAM system dialogs (storage device, save prompts) take their default answer; the
        // runtime draws them as ImGui windows that touch and pad input do not reach.
        "--kernel.headless=true",
        // The runtime caps title memory at 480 MiB. Left 4 Dead settles at 455-468 MiB counted
        // after its first map (the 22 module images count too) and goes over the cap during map
        // loads, which ended the title on the second campaign load (with 512 MiB, the fourth).
        // Reloading the same map returns to the same level, so it does not grow without bound.
        "--runtime.title_memory_mb=0",
    };
    AppendGraphicsDriver(settings);
    AppendGraphicsPreferences(settings);
#ifdef L4D1_LIVECONTAINER
    // argv here belongs to the LiveContainer host process, not to this app:
    // never feed it into the title settings.
    (void)argv;
    NSLog(@"L4D1-LC: settings built (%lu), root=%s", (unsigned long)settings.size(),
          root.c_str());
#else
    for (int i = 1; i < argc; ++i) {
      settings.emplace_back(argv[i]);
    }
#endif
#ifdef L4D1_LIVECONTAINER
    // Skip shader-store seeding on this build: it walks the bundle and the
    // caches before anything is on screen, and the driver records its own
    // store while playing. One less early path to disturb the launch.
    g_shader_store_seeding.push_back("seeding skipped (LiveContainer build)");
    NSLog(@"L4D1-LC: seeding skipped, initializing");
#else
    {
      const auto start = std::chrono::steady_clock::now();
      g_shader_store_seeding = shader_store::SeedFromBundle();
      g_shader_store_seeding.push_back(std::format(
          "seeding took {} ms", std::chrono::duration_cast<std::chrono::milliseconds>(
                                    std::chrono::steady_clock::now() - start)
                                    .count()));
    }
#endif
    // GOTY default.xex picks AppInstaller_360.dll unless the VALV launch
    // data says the install already happened (flags bit 0); the installer
    // phase then relaunches the title, which ends it here, so the game
    // never loads. The content is already seeded into cache: above, so
    // ask the runtime (patch 0020) to seed that launch data and go
    // straight to launcher_360.dll.
    setenv("REX_SEED_VALV_LAUNCH_DATA", "1", 1);
    SDL_SetHint(SDL_HINT_ORIENTATIONS, "LandscapeLeft LandscapeRight");
#ifdef L4D1_LIVECONTAINER
    NSLog(@"L4D1-LC: constructing app (ConfigureShaders string append)");
#endif
    L4d1App game;
#ifdef L4D1_LIVECONTAINER
    NSLog(@"L4D1-LC: app constructed");
#endif
    const bool initialized = static_cast<bool>(game.Init(rex::CLIArgList::Parse(settings)));
#ifdef L4D1_LIVECONTAINER
    NSLog(@"L4D1-LC: Init returned %d", initialized ? 1 : 0);
#endif
    if (initialized) {
      GameOverlay* overlay = nil;
      if (const auto window = game.GetUI().GetNativeWindow();
          window && window->type == rex::NativeWindow::Type::kUIKit) {
        UIWindow* uiWindow = (__bridge UIWindow*)window->window;
        overlay = [[GameOverlay alloc] initWithGraphics:game.GetGraphics()];
        overlay.frame = uiWindow.bounds;
        [uiWindow addSubview:overlay];
      }
      if (game.LaunchTitle()) {
        auto audioReport = std::chrono::steady_clock::now();
        uint64_t audioUnderruns = 0;
        while (game.RunFrame()) {
          @autoreleasepool {
            [overlay refresh];
          }
          // Every 5 s, log mix periods in which a game audio stream had nothing queued.
          if (const auto now = std::chrono::steady_clock::now();
              now - audioReport >= std::chrono::seconds(5)) {
            const rex::apu::AudioStats stats = game.GetAudio().GetStats();
            if (stats.underruns != audioUnderruns) {
              REXLOG_INFO("Audio: {} empty stream periods in the last 5 s; {} streams, {} frames "
                          "queued, latency {} us",
                          stats.underruns - audioUnderruns, stats.open_streams,
                          stats.queued_frames, stats.latency_us);
              audioUnderruns = stats.underruns;
            }
            audioReport = now;
          }
        }
      }
      [overlay disconnect];
    }
    return game.Shutdown();
  }
}

int main(int argc, char** argv) {
#ifdef L4D1_LIVECONTAINER
  return SDL_RunApp(argc, argv, L4d1Main, nullptr);
#else
  return L4d1Main(argc, argv);
#endif
}
