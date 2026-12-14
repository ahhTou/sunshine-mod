/**
 * @file tests/unit/platform/macos/test_session_mirror.mm
 * @brief 显式启用的真实屏幕镜像检查；默认不改变开发者的屏幕布局。
 */

// test includes
#include "../../../tests_common.h"

// standard includes
#include <cstdlib>
#include <filesystem>
#include <map>

// platform includes
#import <Cocoa/Cocoa.h>

// local includes
#include "src/platform/macos/session_mirror.h"

/** @brief 一个实例镜像、另一个实例按记录恢复，模拟异常退出后重启恢复。 */
TEST(MacSessionMirrorNativeTest, MirrorsAndRestoresAcrossInstances) {
  if (!std::getenv("SUNSHINE_MOD_MIRROR_TEST")) {
    GTEST_SKIP() << "真实镜像检查需显式设置 SUNSHINE_MOD_MIRROR_TEST=1";
  }
  CGDirectDisplayID ids[16];
  std::uint32_t count = 0;
  ASSERT_EQ(CGGetOnlineDisplayList(16, ids, &count), kCGErrorSuccess);
  CGDirectDisplayID main_display = CGMainDisplayID();
  std::map<CGDirectDisplayID, CGRect> before;
  for (std::uint32_t i = 0; i < count; ++i) {
    if (CGDisplayIsInMirrorSet(ids[i])) {
      GTEST_SKIP() << "已有镜像设置，保留用户布局";
    }
    before[ids[i]] = CGDisplayBounds(ids[i]);
  }
  if (count < 2) {
    GTEST_SKIP() << "只有一块屏幕，无需镜像";
  }
  auto directory = std::filesystem::temp_directory_path() / "sunshine-mod-mirror-test";
  std::filesystem::create_directories(directory);
  auto record = directory / "session-mirror.plist";
  std::filesystem::remove(record);

  platf::session::mirror::native_t(record.string()).apply("");
  bool all_mirrored = true;
  for (const auto &[id, bounds] : before) {
    if (id != main_display && CGDisplayMirrorsDisplay(id) != main_display) {
      all_mirrored = false;
    }
  }
  bool recorded = std::filesystem::exists(record);
  bool main_unchanged = CGRectEqualToRect(CGDisplayBounds(main_display), before[main_display]);

  platf::session::mirror::native_t(record.string()).restore();
  bool restored = true;
  for (const auto &[id, bounds] : before) {
    if (CGDisplayIsInMirrorSet(id) || !CGRectEqualToRect(CGDisplayBounds(id), bounds)) {
      restored = false;
    }
  }
  EXPECT_TRUE(all_mirrored);
  EXPECT_TRUE(recorded);
  EXPECT_TRUE(main_unchanged);
  EXPECT_TRUE(restored);
  EXPECT_FALSE(std::filesystem::exists(record));
  std::filesystem::remove_all(directory);
}
