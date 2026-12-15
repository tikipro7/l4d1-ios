#!/usr/bin/env python3
"""Mirror runtime-patches/0012 (Vulkan) in the XeniOS Metal renderer.

The iOS host exports rex_host_gpu_paused and sets it while the app is not
active (ios-app/guest_hooks.mm). iOS fails GPU work submitted from the
background, which loses the device / freezes on return. Vulkan already
honours the flag: its presenter refuses to paint and its command processor
waits in EndSubmission. Metal must do the same:

- MetalPresenter::PaintAndPresentImpl returns kNotPresented while paused,
  before asking CAMetalLayer for a drawable. It must not wait: painting can
  run on the UI thread, and the DidBecomeActive notification that clears
  the flag is delivered there, so waiting would deadlock.
- MetalPresenter::RefreshGuestOutputImpl refuses while paused, so the
  guest-output copy is not submitted from the background either.
- MetalCommandProcessor::EndCommandBuffer (the central submission point,
  mirror of Vulkan EndSubmission) waits while paused before committing,
  which also covers the texture-load and tess-prep commits it makes ahead
  of the main command buffer. This runs on the command processor thread.

Usage: apply-0012-metal-pause.py <xenios-source-dir>
Every anchor must match exactly once; anything else aborts the build.
"""
import pathlib
import sys

HELPER = """
namespace {
// An iOS host exports this flag and sets it while the app is not active. iOS
// fails GPU work submitted from the background, which loses the device.
bool HostGpuPaused() {
  static const std::atomic<int>* const flag =
      static_cast<const std::atomic<int>*>(dlsym(RTLD_DEFAULT, "rex_host_gpu_paused"));
  return flag && flag->load(std::memory_order_relaxed) != 0;
}
}  // namespace
"""

EDITS = [
    (
        "src/xenia/ui/metal/metal_presenter.mm",
        "#include <mach/mach_time.h>\n",
        "#include <mach/mach_time.h>\n\n#include <dlfcn.h>\n" + HELPER,
    ),
    (
        "src/xenia/ui/metal/metal_presenter.mm",
        "Presenter::PaintResult MetalPresenter::PaintAndPresentImpl(bool execute_ui_drawers) {\n"
        "  if (!metal_layer_) {",
        "Presenter::PaintResult MetalPresenter::PaintAndPresentImpl(bool execute_ui_drawers) {\n"
        "  if (HostGpuPaused()) {\n"
        "    return PaintResult::kNotPresented;\n"
        "  }\n"
        "  if (!metal_layer_) {",
    ),
    (
        "src/xenia/ui/metal/metal_presenter.mm",
        "    std::function<bool(GuestOutputRefreshContext& context)> refresher, bool& is_8bpc_out_ref) {\n"
        "  // Validate mailbox index",
        "    std::function<bool(GuestOutputRefreshContext& context)> refresher, bool& is_8bpc_out_ref) {\n"
        "  if (HostGpuPaused()) {\n"
        "    is_8bpc_out_ref = false;\n"
        "    return false;\n"
        "  }\n"
        "  // Validate mailbox index",
    ),
    (
        "src/xenia/gpu/metal/metal_command_processor.cc",
        "#include <chrono>\n",
        "#include <chrono>\n#include <thread>\n\n#include <dlfcn.h>\n",
    ),
    (
        "src/xenia/gpu/metal/metal_command_processor.cc",
        "DECLARE_bool(submit_on_primary_buffer_end);\n",
        "DECLARE_bool(submit_on_primary_buffer_end);\n" + HELPER,
    ),
    (
        "src/xenia/gpu/metal/metal_command_processor.cc",
        "void MetalCommandProcessor::EndCommandBuffer(CommandBufferKind next_kind) {\n"
        "  // Before the commit:",
        "void MetalCommandProcessor::EndCommandBuffer(CommandBufferKind next_kind) {\n"
        "  while (HostGpuPaused()) {\n"
        "    std::this_thread::sleep_for(std::chrono::milliseconds(20));\n"
        "  }\n"
        "  // Before the commit:",
    ),
]


def main() -> int:
    root = pathlib.Path(sys.argv[1])
    for rel, anchor, replacement in EDITS:
        path = root / rel
        text = path.read_text()
        if text.count(anchor) != 1:
            print(f"FAIL anchor x{text.count(anchor)} in {rel}: {anchor.splitlines()[0]}")
            return 1
        path.write_text(text.replace(anchor, replacement, 1))
        print(f"patched {rel}: {anchor.splitlines()[0][:60]}")
    print("0012 Metal pause mirror applied")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
