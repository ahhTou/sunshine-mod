/**
 * @file tests/unit/test_macos_session.cpp
 * @brief 本机桌面会话恢复的回归测试，不改变真实桌面。
 */

// test includes
#include "../tests_common.h"

// standard includes
#include <string>
#include <vector>

// local includes
#include "src/platform/macos/session_mirror.h"
#include "src/platform/macos/session_state.h"

namespace {
  /** @brief 记录桌面操作并模拟指针被其他程序重新显示。 */
  struct desktop_t: platf::session::desktop_t {
    bool visible = true;  ///< 模拟系统可见状态。
    bool hide_succeeds = true;  ///< 模拟 API 失败。
    int hides = 0;  ///< 隐藏调用次数。
    int shows = 0;  ///< 显示调用次数。
    int moves = 0;  ///< 程序坞调整次数。
    int restores = 0;  ///< 程序坞恢复次数。
    int position = 0;  ///< 目标位置。
    int mirrors = 0;  ///< 镜像调用次数。
    int mirror_restores = 0;  ///< 取消镜像调用次数。
    std::vector<std::string> calls;  ///< 桌面操作顺序。

    bool hide_cursor() override {
      ++hides;
      if (hide_succeeds) {
        visible = false;
      }
      return hide_succeeds;
    }

    bool cursor_visible() override {
      return visible;
    }

    void show_cursor() override {
      ++shows;
    }

    void move_dock(int target) override {
      ++moves;
      position = target;
      calls.emplace_back("dock");
    }

    void restore_dock() override {
      ++restores;
      calls.emplace_back("restore_dock");
    }

    void mirror_displays() override {
      ++mirrors;
      calls.emplace_back("mirror");
    }

    void restore_displays() override {
      ++mirror_restores;
      calls.emplace_back("restore_mirror");
    }
  };
}  // namespace

/** @brief 多次开始或停止通知不应重复更改桌面。 */
TEST(MacSessionTest, RepeatedNotificationsPreserveOriginalState) {
  desktop_t desktop;
  platf::session::state_t state(desktop);
  state.stop();
  state.start(true, 4);
  state.start(true, 3);
  state.tick();
  EXPECT_EQ(desktop.hides, 1);
  EXPECT_EQ(desktop.moves, 1);
  EXPECT_EQ(desktop.position, 4);
  state.stop();
  state.stop();
  EXPECT_EQ(desktop.shows, 1);
  EXPECT_EQ(desktop.restores, 1);
}

/** @brief 全部关闭时不隐藏指针、不调整程序坞，下轮可使用不同选项。 */
TEST(MacSessionTest, DisabledSettingsAndReconnect) {
  desktop_t desktop;
  platf::session::state_t state(desktop);
  state.start(false, 0);
  state.tick();
  state.stop();
  EXPECT_EQ(desktop.hides, 0);
  EXPECT_EQ(desktop.moves, 0);
  EXPECT_EQ(desktop.shows, 0);
  for (int position : {2, 3, 4}) {
    state.start(true, position);
    EXPECT_EQ(desktop.position, position);
    state.stop();
  }
  EXPECT_EQ(desktop.moves, 3);
  EXPECT_EQ(desktop.hides, 3);
  EXPECT_EQ(desktop.shows, 3);
}

/** @brief 外部显示指针后再次隐藏，结束只配平自己持有的次数。 */
TEST(MacSessionTest, RehidesVisibleCursorAndBalancesOwnCalls) {
  desktop_t desktop;
  platf::session::state_t state(desktop);
  state.start(true, 0);
  desktop.visible = true;
  state.tick();
  state.tick();
  state.stop();
  EXPECT_EQ(desktop.hides, 2);
  EXPECT_EQ(desktop.shows, 2);
  state.tick();
  EXPECT_EQ(desktop.hides, 2);
}

/** @brief 系统拒绝隐藏时不调用反向显示，不接受无效程序坞位置。 */
TEST(MacSessionTest, FailedHideAndInvalidDockDoNotClaimState) {
  desktop_t desktop;
  desktop.hide_succeeds = false;
  platf::session::state_t state(desktop);
  state.start(true, 1);
  state.tick();
  state.stop();
  EXPECT_EQ(desktop.hides, 2);
  EXPECT_EQ(desktop.shows, 0);
  EXPECT_EQ(desktop.moves, 0);
}

/** @brief 镜像先于程序坞调整，结束时先取消镜像、再恢复程序坞；重复通知只镜像一次。 */
TEST(MacSessionTest, MirrorsBeforeDockAndRestoresOnce) {
  desktop_t desktop;
  platf::session::state_t state(desktop);
  state.start(false, 4, true);
  state.start(false, 4, true);
  state.stop();
  state.stop();
  EXPECT_EQ(desktop.mirrors, 1);
  EXPECT_EQ(desktop.mirror_restores, 1);
  EXPECT_EQ(desktop.calls, (std::vector<std::string> {"mirror", "dock", "restore_mirror", "restore_dock"}));
}

/** @brief 断开后很快重连不重复镜像或移动程序坞，指针立即还回并在重连后再次隐藏。 */
TEST(MacSessionTest, QuickReconnectKeepsDisplays) {
  desktop_t desktop;
  platf::session::state_t state(desktop);
  state.pause();
  EXPECT_EQ(desktop.shows, 0);
  state.start(true, 4, true);
  for (int i = 0; i < 3; ++i) {
    state.pause();
    EXPECT_EQ(desktop.shows, i + 1);
    desktop.visible = true;
    state.tick();
    EXPECT_EQ(desktop.hides, i + 1);
    state.start(true, 4, true);
    EXPECT_EQ(desktop.hides, i + 2);
  }
  EXPECT_EQ(desktop.calls, (std::vector<std::string> {"mirror", "dock"}));
  state.pause();
  state.stop();
  EXPECT_EQ(desktop.shows, desktop.hides);
  EXPECT_EQ(desktop.calls, (std::vector<std::string> {"mirror", "dock", "restore_mirror", "restore_dock"}));
}

/** @brief 等待重连期间改了设置，重连时先恢复再按新设置应用。 */
TEST(MacSessionTest, ReconnectWithChangedSettingsReapplies) {
  desktop_t desktop;
  platf::session::state_t state(desktop);
  state.start(false, 4, true);
  state.pause();
  state.start(false, 3, false);
  EXPECT_EQ(desktop.calls, (std::vector<std::string> {"mirror", "dock", "restore_mirror", "restore_dock", "dock"}));
  EXPECT_EQ(desktop.position, 3);
}

/** @brief 关闭镜像时不镜像，但结束时仍尝试清理上次遗留的镜像记录。 */
TEST(MacSessionTest, MirrorDisabledStillCleansUp) {
  desktop_t desktop;
  platf::session::state_t state(desktop);
  state.start(false, 0);
  state.stop();
  EXPECT_EQ(desktop.mirrors, 0);
  EXPECT_EQ(desktop.mirror_restores, 1);
}

/** @brief 推流屏与采集一致：空或非法配置用主屏，合法数字用配置值。 */
TEST(MacSessionMirrorTest, StreamedDisplayFollowsCaptureSelection) {
  using platf::session::mirror::streamed_display;
  EXPECT_EQ(streamed_display("", 2), 2u);
  EXPECT_EQ(streamed_display("5", 2), 5u);
  EXPECT_EQ(streamed_display("5x", 2), 2u);
  EXPECT_EQ(streamed_display("Color LCD", 2), 2u);
}

/** @brief 只镜像不在镜像组里的其他屏幕。 */
TEST(MacSessionMirrorTest, TargetsOtherDisplaysOutsideMirrorSets) {
  using platf::session::mirror::targets;
  EXPECT_EQ(targets({{2, false}, {1, false}, {3, true}}, 2, 2), (std::vector<std::uint32_t> {1}));
  EXPECT_TRUE(targets({{2, false}}, 2, 2).empty());
}

/** @brief 推流屏不是主屏、不在线或已在镜像组时不做任何镜像。 */
TEST(MacSessionMirrorTest, SkipsUnsafeLayouts) {
  using platf::session::mirror::targets;
  EXPECT_TRUE(targets({{2, false}, {1, false}}, 1, 2).empty());
  EXPECT_TRUE(targets({{1, false}}, 2, 2).empty());
  EXPECT_TRUE(targets({{2, true}, {1, true}, {3, false}}, 2, 2).empty());
}
