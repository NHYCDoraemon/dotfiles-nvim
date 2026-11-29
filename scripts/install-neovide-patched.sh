#!/usr/bin/env bash
# install-neovide-patched.sh
#
# 在 macOS 上从源码构建带「光标动画帧背景缓存」补丁的 Neovide 0.17.2，并替换
# /Applications/Neovide.app（官方原版会先备份到 ~/Applications/）。
#
# 补丁做什么：呼吸光标 / 粒子动画的帧只重画光标层，不再整窗重绘。
# 实测空闲 CPU 37.9% -> 10.6%（2400x1400 窗口, 120fps）。
#
# 用法:
#   ./install-neovide-patched.sh                # 构建 + 安装（自动备份官方版）
#   ./install-neovide-patched.sh --no-install   # 只构建
#
# 环境变量:
#   NEOVIDE_VERSION=0.17.2        要构建的上游版本
#   NEOVIDE_BUILD_DIR=~/.cache/neovide-patched
#   NEOVIDE_SOURCE_URL=<url|file://>  自定义源码 tarball（网络慢时可用镜像）
#
# 注意: brew upgrade --cask neovide-app 会把 app 换回官方版，之后重跑本脚本即可。
set -euo pipefail

VERSION="${NEOVIDE_VERSION:-0.17.2}"
TOOLCHAIN="nightly-2026-10-18"
INSTALL=1
[[ "${1:-}" == "--no-install" ]] && INSTALL=0

say() { printf "\033[1;36m==>\033[0m %s\n" "$*"; }
die() { printf "\033[1;31m错误:\033[0m %s\n" "$*" >&2; exit 1; }

[[ "$(uname -s)" == "Darwin" ]] || die "此脚本只支持 macOS"

# --- 依赖检查 -------------------------------------------------------------
xcode-select -p >/dev/null 2>&1 || die "缺少 Xcode Command Line Tools：xcode-select --install"
command -v cargo  >/dev/null || die "缺少 Rust：curl https://sh.rustup.rs -sSf | sh"
command -v rustup >/dev/null || die "缺少 rustup"

if ! rustup toolchain list | grep -q "$TOOLCHAIN"; then
  say "安装 Rust 工具链 $TOOLCHAIN"
  rustup toolchain install "$TOOLCHAIN" --profile minimal
fi

# --- 源码 + 补丁 ----------------------------------------------------------
SRC_ROOT="${NEOVIDE_BUILD_DIR:-$HOME/.cache/neovide-patched}"
mkdir -p "$SRC_ROOT"
cd "$SRC_ROOT"

SRC_TARBALL="neovide-$VERSION.tar.gz"
SRC_URL="${NEOVIDE_SOURCE_URL:-https://codeload.github.com/neovide/neovide/tar.gz/refs/tags/$VERSION}"
if [[ ! -d "neovide-$VERSION" ]]; then
  say "下载源码：$SRC_URL"
  curl -fL --retry 3 --retry-delay 2 -o "$SRC_TARBALL" "$SRC_URL"
  tar xzf "$SRC_TARBALL"
fi
cd "neovide-$VERSION"

if [[ ! -f .cursor-cache-patched ]]; then
  say "应用光标背景缓存补丁"
  PATCH_FILE="$(mktemp)"
  cat > "$PATCH_FILE" <<'NEOVIDE_PATCH_EOF'
diff -ruN pristine/neovide-0.17.2/src/renderer/metal.rs nv-src/neovide-0.17.2/src/renderer/metal.rs
--- a/src/renderer/metal.rs	2026-11-04 20:29:00
+++ b/src/renderer/metal.rs	2026-11-19 13:44:19
@@ -14,9 +14,11 @@
 use objc2_metal::MTLTexture;
 use objc2_quartz_core::CAMetalDrawable;
 use objc2_quartz_core::CAMetalLayer;
+use skia_safe::AlphaType;
 use skia_safe::Canvas;
 use skia_safe::ColorSpace;
 use skia_safe::ColorType;
+use skia_safe::ImageInfo;
 use skia_safe::Surface;
 use skia_safe::SurfaceProps;
 use skia_safe::SurfacePropsFlags;
@@ -185,13 +187,44 @@
     fn canvas(&mut self) -> &Canvas {
         tracy_gpu_zone!("canvas");
 
-        self.move_to_next_frame();
+        if self.metal_drawable_surface.is_none() {
+            self.move_to_next_frame();
+        }
 
         self.metal_drawable_surface
             .as_mut()
             .expect("Not metal drawable surface now.")
             .surface
             .canvas()
+    }
+
+    fn create_offscreen_surface(&mut self, width: i32, height: i32) -> Option<Surface> {
+        tracy_gpu_zone!("create_offscreen_surface");
+
+        let render_settings = self.settings.get::<RendererSettings>();
+        let surface_props = SurfaceProps::new_with_text_properties(
+            SurfacePropsFlags::default(),
+            render_settings.pixel_geometry.into(),
+            render_settings.text_contrast,
+            render_settings.text_gamma,
+        );
+        let image_info = ImageInfo::new(
+            (width, height),
+            ColorType::BGRA8888,
+            AlphaType::Premul,
+            ColorSpace::new_srgb(),
+        );
+
+        gpu::surfaces::render_target(
+            &mut self.context,
+            gpu::Budgeted::Yes,
+            &image_info,
+            None,
+            SurfaceOrigin::TopLeft,
+            Some(&surface_props),
+            None,
+            None,
+        )
     }
 
     fn resize(&mut self) {
diff -ruN pristine/neovide-0.17.2/src/renderer/mod.rs nv-src/neovide-0.17.2/src/renderer/mod.rs
--- a/src/renderer/mod.rs	2026-11-04 20:29:00
+++ b/src/renderer/mod.rs	2026-11-19 14:05:29
@@ -34,6 +34,7 @@
 use skia_safe::Canvas;
 use skia_safe::Color4f;
 use skia_safe::Paint;
+use skia_safe::Surface;
 use skia_safe::gpu::FlushError;
 #[cfg(feature = "profiling")]
 use skia_safe::graphics::font_cache_count_limit;
@@ -217,6 +218,17 @@
     message_selection: Option<MessageSelection>,
     startup_messages: Vec<StartupMessage>,
     startup_message_ui_restored: bool,
+
+    /// Offscreen rasterization of everything except the cursor overlay.
+    ///
+    /// Neovide historically repainted the entire window for every frame of a
+    /// continuous cursor animation (smooth blink, vfx particles): at 120 Hz on
+    /// a Retina window that costs tens of percent of one core to change a 1-2
+    /// cell area. The background is now cached here and only re-rasterized when
+    /// something other than the cursor actually changed.
+    background_surface: Option<Surface>,
+    background_dirty: bool,
+    background_cache_enabled: bool,
 }
 
 /// Results of processing the draw commands from the command channel.
@@ -267,6 +279,9 @@
             message_selection: None,
             startup_messages: Vec::new(),
             startup_message_ui_restored: false,
+            background_surface: None,
+            background_dirty: true,
+            background_cache_enabled: std::env::var("NEOVIDE_NO_BG_CACHE").is_err(),
         }
     }
 
@@ -282,8 +297,116 @@
 
     pub fn prepare_frame(&mut self) -> ShouldRender { self.cursor_renderer.prepare_frame() }
 
-    pub fn draw_frame(&mut self, root_canvas: &Canvas, content_region: &PixelRect<f32>, dt: f32) {
+    pub fn draw_frame(
+        &mut self,
+        skia_renderer: &mut dyn SkiaRenderer,
+        content_region: &PixelRect<f32>,
+        dt: f32,
+    ) {
         tracy_zone!("renderer_draw_frame");
+
+        let window_size = skia_renderer.window().inner_size();
+        let (width, height) = (window_size.width as i32, window_size.height as i32);
+
+        // Fallback: no cache (OpenGL/D3D, explicit opt-out, or degenerate size).
+        if !self.background_cache_enabled || width <= 0 || height <= 0 {
+            let canvas = skia_renderer.canvas();
+            self.draw_background(canvas, content_region);
+            self.draw_overlay(canvas, content_region, dt);
+            return;
+        }
+
+        let size_matches = self
+            .background_surface
+            .as_ref()
+            .map(|surface| surface.width() == width && surface.height() == height)
+            .unwrap_or(false);
+        if !size_matches {
+            self.background_surface = skia_renderer.create_offscreen_surface(width, height);
+            self.background_dirty = true;
+        }
+
+        if self.background_surface.is_none() {
+            let canvas = skia_renderer.canvas();
+            self.draw_background(canvas, content_region);
+            self.draw_overlay(canvas, content_region, dt);
+            return;
+        }
+
+        // Only re-rasterize the window contents when something other than the
+        // cursor changed; cursor blink/vfx frames reuse the cached surface.
+        if self.background_dirty {
+            let mut surface = self.background_surface.take().expect("cached background surface");
+            self.draw_background(surface.canvas(), content_region);
+            if let Ok(dump_path) = std::env::var("NEOVIDE_BG_CACHE_DUMP") {
+                let info = surface.image_info();
+                let (width, height) = (info.width(), info.height());
+                let mut pixels = vec![0u8; (width * height * 4) as usize];
+                if surface.read_pixels(&info, &mut pixels, (width * 4) as usize, (0, 0)) {
+                    for pixel in pixels.chunks_exact_mut(4) {
+                        pixel.swap(0, 2);
+                    }
+                    let _ = image::save_buffer(
+                        &dump_path,
+                        &pixels,
+                        width as u32,
+                        height as u32,
+                        image::ExtendedColorType::Rgba8,
+                    );
+                }
+            }
+            self.background_surface = Some(surface);
+            self.background_dirty = false;
+        }
+
+        let cached = match self.background_surface.as_mut() {
+            Some(surface) => Some(surface.image_snapshot()),
+            None => None,
+        };
+        let canvas = skia_renderer.canvas();
+        if let Some(image) = cached {
+            canvas.clear(skia_safe::Color::TRANSPARENT);
+            canvas.draw_image(&image, (0.0, 0.0), None);
+
+            static COMPOSITE_DUMPED: std::sync::atomic::AtomicBool =
+                std::sync::atomic::AtomicBool::new(false);
+            if let Ok(dump_path) = std::env::var("NEOVIDE_COMPOSITE_DUMP") {
+                if !COMPOSITE_DUMPED.swap(true, std::sync::atomic::Ordering::Relaxed) {
+                    if let Some(mut dump_surface) =
+                        skia_safe::surfaces::raster_n32_premul((width, height))
+                    {
+                        dump_surface.canvas().draw_image(&image, (0.0, 0.0), None);
+                        self.draw_overlay(dump_surface.canvas(), content_region, dt);
+                        let info = dump_surface.image_info();
+                        let mut pixels = vec![0u8; (width * height * 4) as usize];
+                        if dump_surface.read_pixels(
+                            &info,
+                            &mut pixels,
+                            (width * 4) as usize,
+                            (0, 0),
+                        ) {
+                            for pixel in pixels.chunks_exact_mut(4) {
+                                pixel.swap(0, 2);
+                            }
+                            match image::save_buffer(
+                                &dump_path,
+                                &pixels,
+                                width as u32,
+                                height as u32,
+                                image::ExtendedColorType::Rgba8,
+                            ) {
+                                Ok(()) => log::info!("composite frame dumped to {dump_path}"),
+                                Err(error) => log::error!("failed to dump composite: {error}"),
+                            }
+                        }
+                    }
+                }
+            }
+        }
+        self.draw_overlay(canvas, content_region, dt);
+    }
+
+    fn draw_background(&mut self, root_canvas: &Canvas, content_region: &PixelRect<f32>) {
         let window_settings = self.settings.get::<WindowSettings>();
         let opacity = if window_settings.normal_opacity < 1.0 {
             window_settings.normal_opacity
@@ -414,15 +537,26 @@
 
         self.window_regions =
             root_window_regions.into_iter().chain(floating_window_regions).collect();
+        root_canvas.restore();
+    }
+
+    /// Cheap per-frame layer: cursor, message selection, progress bar, profiler.
+    /// Everything here is small enough that redrawing it every frame is fine.
+    fn draw_overlay(&mut self, root_canvas: &Canvas, content_region: &PixelRect<f32>, dt: f32) {
+        let grid_scale = self.grid_renderer.grid_scale;
+
+        root_canvas.save();
+        root_canvas.reset_matrix();
+        root_canvas.clip_rect(to_skia_rect(content_region), None, Some(false));
+
         self.draw_message_selection(root_canvas, grid_scale);
         self.cursor_renderer.draw(&mut self.grid_renderer, root_canvas);
 
         self.profiler.draw(root_canvas, dt);
 
-        let grid_size = self.get_grid_size();
-
         root_canvas.restore();
 
+        let grid_size = self.get_grid_size();
         let progress_bar_settings = self.settings.get::<ProgressBarSettings>();
         self.progress_bar.draw(&progress_bar_settings, root_canvas, &self.grid_renderer, grid_size);
 
@@ -524,6 +658,11 @@
         let mut animating =
             windows.fold(false, |acc, window| acc | window.animate(&settings, grid_rect, dt));
 
+        // Scroll/position animations move grid content, not just the cursor.
+        if animating {
+            self.background_dirty = true;
+        }
+
         let windows = &self.rendered_windows;
         let grid_scale = self.grid_renderer.grid_scale;
         self.cursor_renderer.update_cursor_destination(grid_scale, windows);
@@ -538,6 +677,7 @@
     }
 
     pub fn handle_config_changed(&mut self, config: RendererHotReloadConfigs) {
+        self.background_dirty = true;
         match config {
             RendererHotReloadConfigs::Font(font) => {
                 let font = *font;
@@ -604,6 +744,7 @@
     }
 
     fn update_scale_factor(&mut self) {
+        self.background_dirty = true;
         self.grid_renderer
             .handle_scale_factor_update(self.os_scale_factor * self.user_scale_factor);
     }
@@ -616,6 +757,11 @@
     }
 
     fn handle_draw_command(&mut self, draw_command: DrawCommand, result: &mut DrawCommandResult) {
+        // Anything but the cursor itself changes what is *under* the cursor
+        // overlay, so the cached background must be re-rasterized.
+        if !matches!(&draw_command, DrawCommand::UpdateCursor(_) | DrawCommand::ModeChanged(_)) {
+            self.background_dirty = true;
+        }
         match draw_command {
             DrawCommand::Window { grid_id, command: WindowDrawCommand::Close } => {
                 self.rendered_windows.remove(&grid_id);
@@ -745,6 +891,7 @@
         self.message_selection = None;
         self.startup_messages.clear();
         self.startup_message_ui_restored = false;
+        self.background_dirty = true;
     }
 
     pub fn get_cursor_destination(&self) -> PixelPos<f32> { self.cursor_renderer.get_destination() }
@@ -837,6 +984,10 @@
     fn flush(&mut self) -> Result<(), FlushError>;
     fn swap_buffers(&mut self);
     fn canvas(&mut self) -> &Canvas;
+    /// Create an offscreen GPU surface that persists across frames, used to
+    /// cache the non-cursor part of the window. Renderers that cannot provide
+    /// one (OpenGL/D3D) return None and keep the historical full repaint.
+    fn create_offscreen_surface(&mut self, _width: i32, _height: i32) -> Option<Surface> { None }
     fn resize(&mut self);
     fn create_vsync(&self, proxy: EventLoopProxy<EventPayload>) -> VSync;
     #[cfg(feature = "gpu_profiling")]
diff -ruN pristine/neovide-0.17.2/src/window/wrapper/mod.rs nv-src/neovide-0.17.2/src/window/wrapper/mod.rs
--- a/src/window/wrapper/mod.rs	2026-11-04 20:29:00
+++ b/src/window/wrapper/mod.rs	2026-11-19 13:44:19
@@ -1082,7 +1082,7 @@
         {
             let mut renderer = route.window.renderer.borrow_mut();
             let mut skia_renderer = route.window.skia_renderer.borrow_mut();
-            renderer.draw_frame(skia_renderer.canvas(), &content_rect, dt);
+            renderer.draw_frame(&mut **skia_renderer, &content_rect, dt);
 
             if let Err(error) = skia_renderer.flush() {
                 log::error!("Failed to flush frame: {error}");
NEOVIDE_PATCH_EOF
  patch -p1 --forward < "$PATCH_FILE"
  rm -f "$PATCH_FILE"
  touch .cursor-cache-patched
fi

# --- 构建 -----------------------------------------------------------------
say "编译（首次约 3-10 分钟）"
cargo build --release

BUILT="target/release/neovide"
[[ -x "$BUILT" ]] || die "构建产物不存在：$BUILT"
BUILT_VERSION="$("$BUILT" --version | awk '{print $2}')"
say "构建完成：neovide $BUILT_VERSION"

if [[ $INSTALL -eq 0 ]]; then
  say "--no-install：产物在 $SRC_ROOT/neovide-$VERSION/$BUILT"
  exit 0
fi

# --- 安装 -----------------------------------------------------------------
APP="/Applications/Neovide.app"
[[ -d "$APP" ]] || die "未找到 $APP，请先执行：brew install --cask neovide-app"

if pgrep -f "Neovide.app/Contents/MacOS/neovide|/opt/homebrew/bin/neovide" >/dev/null; then
  die "Neovide 正在运行，请先退出后重试（osascript -e 'quit app \"Neovide\"'）"
fi

BACKUP="$HOME/Applications/Neovide-official-$BUILT_VERSION.app"
if [[ ! -d "$BACKUP" ]]; then
  say "备份官方版：$BACKUP"
  mkdir -p "$HOME/Applications"
  cp -R "$APP" "$BACKUP"
fi

say "替换二进制并 ad-hoc 签名"
cp "$BUILT" "$APP/Contents/MacOS/neovide"
codesign --force --deep --sign - "$APP"
"$APP/Contents/MacOS/neovide" --version

say "完成"
printf "  官方原版: %s\n" "$BACKUP"
printf "  回退命令: rm -rf %s && cp -R %s %s\n" "$APP" "$BACKUP" "$APP"
printf "  注意: brew upgrade --cask neovide-app 会覆盖补丁，需要重跑本脚本\n"
