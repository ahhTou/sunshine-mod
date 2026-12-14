/**
 * @file src/platform/macos/session_mirror.mm
 * @brief 推流期间镜像其他屏幕的原生实现，只使用公开的 Quartz Display Services 接口。
 */

// standard includes
#include <charconv>
#include <chrono>
#include <cmath>
#include <set>
#include <thread>
#include <utility>

// platform includes
#import <Cocoa/Cocoa.h>

// local includes
#include "session_mirror.h"
#include "src/logging.h"

namespace platf::session::mirror {
  std::uint32_t streamed_display(std::string_view output_name, std::uint32_t main_display) {
    if (output_name.empty()) {
      return main_display;
    }
    std::uint32_t id {};
    const auto *end = output_name.data() + output_name.size();
    const auto [ptr, ec] = std::from_chars(output_name.data(), end, id);
    return ec == std::errc {} && ptr == end ? id : main_display;
  }

  std::vector<std::uint32_t> targets(const std::vector<display_info_t> &online, std::uint32_t streamed, std::uint32_t main_display) {
    std::vector<std::uint32_t> result;
    if (streamed != main_display) {
      return result;
    }
    bool found = false;
    for (const auto &display : online) {
      if (display.id == streamed) {
        if (display.in_mirror_set) {
          return {};
        }
        found = true;
      } else if (!display.in_mirror_set) {
        result.push_back(display.id);
      }
    }
    if (!found) {
      return {};
    }
    return result;
  }

  namespace {
    /** @brief 当前在线屏幕及其镜像状态。 */
    std::vector<display_info_t> online_displays() {
      CGDirectDisplayID ids[16];
      std::uint32_t count = 0;
      std::vector<display_info_t> result;
      if (CGGetOnlineDisplayList(16, ids, &count) != kCGErrorSuccess) {
        return result;
      }
      for (std::uint32_t i = 0; i < count; ++i) {
        result.push_back({ids[i], CGDisplayIsInMirrorSet(ids[i]) != 0});
      }
      return result;
    }

    /** @brief 显示配置异步生效，轮询最多两秒。 */
    template<class F>
    bool wait_until(F done) {
      for (int attempt = 0; attempt < 40; ++attempt) {
        if (done()) {
          return true;
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(50));
      }
      return done();
    }

    /** @brief 记录一块屏幕镜像前的位置与分辨率。 */
    NSDictionary *snapshot(CGDirectDisplayID id) {
      CGRect bounds = CGDisplayBounds(id);
      NSMutableDictionary *saved = [NSMutableDictionary dictionaryWithDictionary:@{
        @"id": @(id),
        @"x": @((int) bounds.origin.x),
        @"y": @((int) bounds.origin.y),
      }];
      if (CGDisplayModeRef mode = CGDisplayCopyDisplayMode(id)) {
        saved[@"width"] = @(CGDisplayModeGetWidth(mode));
        saved[@"height"] = @(CGDisplayModeGetHeight(mode));
        saved[@"pixel_width"] = @(CGDisplayModeGetPixelWidth(mode));
        saved[@"pixel_height"] = @(CGDisplayModeGetPixelHeight(mode));
        saved[@"refresh"] = @(CGDisplayModeGetRefreshRate(mode));
        CGDisplayModeRelease(mode);
      }
      return saved;
    }

    /** @brief 分辨率与刷新率是否与记录一致。 */
    bool mode_matches(CGDisplayModeRef mode, NSDictionary *saved) {
      return CGDisplayModeGetWidth(mode) == [saved[@"width"] unsignedLongValue] &&
             CGDisplayModeGetHeight(mode) == [saved[@"height"] unsignedLongValue] &&
             CGDisplayModeGetPixelWidth(mode) == [saved[@"pixel_width"] unsignedLongValue] &&
             CGDisplayModeGetPixelHeight(mode) == [saved[@"pixel_height"] unsignedLongValue] &&
             std::abs(CGDisplayModeGetRefreshRate(mode) - [saved[@"refresh"] doubleValue]) < 0.5;
    }

    /** @brief 取消镜像后系统通常会自己恢复分辨率；没恢复时按记录找回原模式。 */
    void restore_mode(CGDirectDisplayID id, NSDictionary *saved) {
      if (!saved[@"width"]) {
        return;
      }
      CGDisplayModeRef current = CGDisplayCopyDisplayMode(id);
      bool same = current && mode_matches(current, saved);
      if (current) {
        CGDisplayModeRelease(current);
      }
      if (same) {
        return;
      }
      NSDictionary *options = @{(__bridge NSString *) kCGDisplayShowDuplicateLowResolutionModes: @YES};
      CFArrayRef modes = CGDisplayCopyAllDisplayModes(id, (__bridge CFDictionaryRef) options);
      if (!modes) {
        return;
      }
      for (CFIndex i = 0; i < CFArrayGetCount(modes); ++i) {
        auto mode = (CGDisplayModeRef) CFArrayGetValueAtIndex(modes, i);
        if (mode_matches(mode, saved)) {
          CGDisplayConfigRef config = nullptr;
          if (CGBeginDisplayConfiguration(&config) == kCGErrorSuccess) {
            CGConfigureDisplayWithDisplayMode(config, id, mode, nullptr);
            if (CGCompleteDisplayConfiguration(config, kCGConfigureForSession) != kCGErrorSuccess) {
              BOOST_LOG(warning) << "屏幕 " << id << " 分辨率恢复失败";
            }
          }
          break;
        }
      }
      CFRelease(modes);
    }
  }  // namespace

  native_t::native_t(std::string record_path):
      record_path_(std::move(record_path)) {}

  void native_t::apply(std::string_view output_name) {
    @autoreleasepool {
      // 上次异常退出留下的记录必须先恢复，不能被本轮覆盖。
      restore();
      NSString *path = [NSString stringWithUTF8String:record_path_.c_str()];
      if ([[NSFileManager defaultManager] fileExistsAtPath:path]) {
        BOOST_LOG(warning) << "镜像恢复记录尚未清除，本轮不镜像";
        return;
      }
      CGDirectDisplayID main_display = CGMainDisplayID();
      CGDirectDisplayID streamed = streamed_display(output_name, main_display);
      if (streamed != main_display) {
        BOOST_LOG(info) << "推流屏 " << streamed << " 不是主屏，不镜像其他屏幕";
        return;
      }
      auto ids = targets(online_displays(), streamed, main_display);
      if (ids.empty()) {
        return;
      }
      NSMutableArray *records = [NSMutableArray array];
      for (auto id : ids) {
        [records addObject:snapshot(id)];
      }
      if (![records writeToFile:path atomically:YES]) {
        BOOST_LOG(warning) << "无法保存镜像恢复记录，本轮不镜像";
        return;
      }
      CGRect before = CGDisplayBounds(streamed);
      CGDisplayConfigRef config = nullptr;
      if (CGBeginDisplayConfiguration(&config) != kCGErrorSuccess) {
        restore();
        return;
      }
      for (auto id : ids) {
        CGConfigureDisplayMirrorOfDisplay(config, id, streamed);
      }
      if (CGCompleteDisplayConfiguration(config, kCGConfigureForSession) != kCGErrorSuccess) {
        BOOST_LOG(warning) << "镜像其他屏幕失败";
        restore();
        return;
      }
      bool mirrored = wait_until([&] {
        for (auto id : ids) {
          if (CGDisplayMirrorsDisplay(id) != streamed) {
            return false;
          }
        }
        return true;
      });
      // 推流屏位置或主屏一旦变化，鼠标坐标会偏，立即撤回。
      if (!mirrored || !CGRectEqualToRect(CGDisplayBounds(streamed), before) || CGMainDisplayID() != streamed) {
        BOOST_LOG(warning) << "镜像未按预期生效或推流屏位置变化，已撤回";
        restore();
        return;
      }
      BOOST_LOG(info) << "推流期间已把 " << ids.size() << " 块屏幕设为推流屏 " << streamed << " 的镜像";
    }
  }

  void native_t::restore() {
    @autoreleasepool {
      NSString *path = [NSString stringWithUTF8String:record_path_.c_str()];
      if (![[NSFileManager defaultManager] fileExistsAtPath:path]) {
        return;
      }
      NSArray *records = [NSArray arrayWithContentsOfFile:path];
      if (!records) {
        BOOST_LOG(warning) << "镜像恢复记录无法读取，已删除";
        [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
        return;
      }
      std::set<CGDirectDisplayID> online;
      for (const auto &display : online_displays()) {
        online.insert(display.id);
      }
      // 拔掉的屏幕无法恢复，重新接上时由系统决定布局。
      NSMutableArray *present = [NSMutableArray array];
      for (NSDictionary *saved in records) {
        if (online.count([saved[@"id"] unsignedIntValue])) {
          [present addObject:saved];
        }
      }
      CGDisplayConfigRef config = nullptr;
      bool changed = false;
      if (CGBeginDisplayConfiguration(&config) == kCGErrorSuccess) {
        for (NSDictionary *saved in present) {
          CGDirectDisplayID id = [saved[@"id"] unsignedIntValue];
          if (CGDisplayMirrorsDisplay(id) != kCGNullDirectDisplay) {
            CGConfigureDisplayMirrorOfDisplay(config, id, kCGNullDirectDisplay);
            changed = true;
          }
        }
        if (!changed) {
          CGCancelDisplayConfiguration(config);
        } else if (CGCompleteDisplayConfiguration(config, kCGConfigureForSession) != kCGErrorSuccess) {
          BOOST_LOG(warning) << "取消镜像失败，保留记录供下次启动重试";
          return;
        }
      }
      auto unmirrored = [&] {
        for (NSDictionary *saved in present) {
          if (CGDisplayMirrorsDisplay([saved[@"id"] unsignedIntValue]) != kCGNullDirectDisplay) {
            return false;
          }
        }
        return true;
      };
      if (!wait_until(unmirrored)) {
        BOOST_LOG(warning) << "取消镜像未完成，保留记录供下次启动重试";
        return;
      }
      auto origin_matches = [](NSDictionary *saved) {
        CGRect bounds = CGDisplayBounds([saved[@"id"] unsignedIntValue]);
        return (int) bounds.origin.x == [saved[@"x"] intValue] && (int) bounds.origin.y == [saved[@"y"] intValue];
      };
      // 系统取消镜像后通常放回原位，先等它完成，没回到原位再自己设置。
      wait_until([&] {
        for (NSDictionary *saved in present) {
          if (!origin_matches(saved)) {
            return false;
          }
        }
        return true;
      });
      for (NSDictionary *saved in present) {
        CGDirectDisplayID id = [saved[@"id"] unsignedIntValue];
        restore_mode(id, saved);
        if (!origin_matches(saved) && CGBeginDisplayConfiguration(&config) == kCGErrorSuccess) {
          CGConfigureDisplayOrigin(config, id, [saved[@"x"] intValue], [saved[@"y"] intValue]);
          if (CGCompleteDisplayConfiguration(config, kCGConfigureForSession) != kCGErrorSuccess) {
            BOOST_LOG(warning) << "屏幕 " << id << " 位置恢复失败";
          }
        }
      }
      [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
      if (!present.count) {
        return;
      }
      BOOST_LOG(info) << "已取消推流期间设置的 " << present.count << " 块屏幕镜像";
    }
  }
}  // namespace platf::session::mirror
