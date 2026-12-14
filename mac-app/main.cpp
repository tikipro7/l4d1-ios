// Windowed macOS host for the same translated code, for testing without a phone.

#include <rex/app/title_app.h>
#include <rex/kernel/title_runtime.h>

#include "generated/default/l4d1_init.h"
#include "renderer_options.h"

void StartInputScript();  // input_script.cpp

class L4d1App : public rex::app::TitleApp {
 public:
  L4d1App() : TitleApp("l4d1", kPPCImageConfig) {
    // L4D1_BACKGROUND_SHADERS=1 or 0 stands for the switch in the iOS app's settings.
    const char* background = std::getenv("L4D1_BACKGROUND_SHADERS");
    l4d1::ConfigureShaders(background ? *background == '1' : l4d1::kBackgroundByDefault);
  }

 protected:
  rex::Result<void> OnTitleLaunch(rex::kernel::TitleRuntime& title) override {
    StartInputScript();
    return TitleApp::OnTitleLaunch(title);
  }
};

REX_TITLE_APP(L4d1App)
