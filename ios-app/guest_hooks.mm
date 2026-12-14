// Host-side state the runtime looks up by name, and the place for replacements of guest functions.

#import <UIKit/UIKit.h>

#include <atomic>

// The runtime's GPU code looks this flag up by name and stops submitting while it is set. iOS
// rejects GPU work from an app that is not in the foreground, and the Vulkan device is lost.
extern "C" __attribute__((used, visibility("default"))) std::atomic<int> rex_host_gpu_paused{0};

__attribute__((constructor)) static void ObserveAppActivity() {
  NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
  [center addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:nil
                  usingBlock:^(NSNotification*) { rex_host_gpu_paused.store(1); }];
  [center addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil
                  usingBlock:^(NSNotification*) { rex_host_gpu_paused.store(0); }];
}
