/**
 * @file src/platform/macos/session_mirror.h
 * @brief 推流期间把其他屏幕设为推流屏的镜像，让窗口并到推流屏上。
 */
#pragma once

// standard includes
#include <cstdint>
#include <string>
#include <string_view>
#include <vector>

namespace platf::session::mirror {
  /** @brief 选择镜像目标时需要的屏幕状态。 */
  struct display_info_t {
    std::uint32_t id;  ///< 屏幕 ID。
    bool in_mirror_set;  ///< 已经处在某个镜像组里（用户自己设置的镜像不接管）。
  };

  /**
   * @brief 解析推流屏：配置了合法 ID 就用它，否则与采集一样使用主屏。
   *
   * @param output_name 配置里的 `output_name`。
   * @param main_display 当前主屏 ID。
   * @return 推流屏 ID。
   */
  std::uint32_t streamed_display(std::string_view output_name, std::uint32_t main_display);

  /**
   * @brief 选出要镜像到推流屏的屏幕。
   *
   * 推流屏不是主屏时返回空：镜像可能改变主屏和推流屏坐标，而采集初始化时算好的指针范围不会随之更新。
   * 推流屏或候选屏已在镜像组里的也不处理，避免改动用户自己的镜像设置。
   *
   * @param online 当前在线的屏幕。
   * @param streamed 推流屏 ID。
   * @param main_display 当前主屏 ID。
   * @return 要设为推流屏镜像的屏幕 ID。
   */
  std::vector<std::uint32_t> targets(const std::vector<display_info_t> &online, std::uint32_t streamed, std::uint32_t main_display);

  /** @brief 原生实现：镜像其他屏幕，恢复记录写在配置目录。 */
  class native_t {
  public:
    /**
     * @brief 绑定恢复记录路径，不立即改变屏幕。
     *
     * @param record_path 恢复记录文件路径。
     */
    explicit native_t(std::string record_path);

    /**
     * @brief 先写恢复记录再镜像；推流屏位置变化或失败时立即撤回。
     *
     * @param output_name 配置里的 `output_name`。
     */
    void apply(std::string_view output_name);

    /** @brief 取消本程序设置的镜像并还原位置与分辨率；确认完成后删除记录，失败则保留到下次启动。 */
    void restore();

  private:
    std::string record_path_;  ///< 恢复记录文件路径。
  };
}  // namespace platf::session::mirror
