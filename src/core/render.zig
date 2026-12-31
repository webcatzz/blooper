//! Rendering.
//!
//! - Rendering operations are collected in a `Queue` and flushed to the GPU by
//!   calling `Queue.flush`.
//! - Rendering operations take logical pixel coordinates, which are scaled
//!   up on the GPU to true display coordinates.
//! - All rendering uses a single 255-by-255 spritesheet texture, which is
//!   loaded when a `Queue` is initialized and used for the entirety of its
//!   lifetime.
//! - The spritesheet defines a number of slices that are compiled in as
//!   constants during build time and enumerated in `Sprite`.
//!
//! `Queue` provides draw calls with varying levels of abstraction. The user may
//!
//! - draw arbitrary vertices,
//! - draw arbitrary slices of the spritesheet, or
//! - draw predefined `Sprite`s.

const ase = @import("ase");
const builtin = @import("builtin");
const ig = @import("imgui");
const loop = @import("loop.zig");
const math = @import("math");
const opts = @import("opts");
const shd = @import("shd");
const sokol = @import("sokol");
const std = @import("std");

/// A multiplier applied to all vertex positions.
///
/// Should be kept in sync with the shader implementation.
pub const scale = 3;

/// A queue of rendering operations.
pub const Queue = struct {
    command_buffer: std.ArrayList(Command) = .empty,
    vertex_buffer: std.ArrayList(Vertex) = .empty,
    gpa: std.mem.Allocator,

    gpu_vertex_buffer: sokol.gfx.Buffer = .{ .id = sokol.gfx.invalid_id },
    gpu_vertex_buffer_capacity: u32 = 0,
    gpu_image: sokol.gfx.Image,
    gpu_view: sokol.gfx.View,
    gpu_sampler: sokol.gfx.Sampler,
    gpu_color_buffer: sokol.gfx.Buffer,
    gpu_color_buffer_view: sokol.gfx.View,
    gpu_pipeline: sokol.gfx.Pipeline,

    /// If not `null`, the queue has encountered an error and will return it on
    /// the next call to `flush`.
    pending_error: ?Error = null,

    /// An error that might occur while drawing.
    pub const Error = error{OutOfMemory};

    /// A rendering operation.
    const Command = union(enum) {
        /// Draws the next *n* vertices from the vertex buffer.
        draw: u32,

        /// Samples a repeating slice in subsequent commands rather than the
        /// full spritesheet.
        enable_repeat: math.Rect(u8),
        /// Samples the full spritesheet in subsequent commands.
        disable_repeat,

        /// Sets the color at `index` in the palette to `color`.
        recolor: struct { index: Color.Index, color: Color },
        /// Resets the palette to its initial state.
        reset_palette,
        /// Applies the palette to subsequent commands.
        apply_palette,

        /// Sets the dithering mode used by subsequent drawing operations.
        dither: Dither,

        /// Sets the clipping rectangle.
        clip: math.Rect(i32),
        /// Removes the clipping rectangle.
        unclip,
    };

    /// A chunk of data passed to the vertex shader.
    ///
    /// Should be kept in sync with the shader implementation.
    pub const Vertex = extern struct {
        x: f32,
        y: f32,
        u: f32,
        v: f32,
    };

    /// Returns a new rendering queue.
    ///
    /// The queue is owned by the caller and should be freed by calling
    /// `deinit`.
    pub fn init(gpa: std.mem.Allocator, io: std.Io) !Queue {
        const spritesheet = try loadSpritesheet(gpa, io);

        const view = sokol.gfx.makeView(.{
            .label = "Spritesheet view",
            .texture = .{ .image = spritesheet.image },
        });

        const sampler = sokol.gfx.makeSampler(.{
            .label = "Spritesheet sampler",
        });

        const color_buffer_view = sokol.gfx.makeView(.{
            .label = "Palette colors view",
            .storage_buffer = .{ .buffer = spritesheet.color_buffer },
        });

        const shader = sokol.gfx.makeShader(shd.basicShaderDesc(sokol.gfx.queryBackend()));

        const pipeline = sokol.gfx.makePipeline(init: {
            var desc: sokol.gfx.PipelineDesc = .{};
            desc.label = "Pipeline";
            desc.shader = shader;
            desc.layout.attrs[shd.ATTR_basic_vert_pos_px] = .{ .format = .FLOAT2 };
            desc.layout.attrs[shd.ATTR_basic_vert_uv_px] = .{ .format = .FLOAT2 };
            desc.colors[0].blend.enabled = true;
            desc.colors[0].blend.src_factor_rgb = .SRC_ALPHA;
            desc.colors[0].blend.dst_factor_rgb = .ONE_MINUS_SRC_ALPHA;
            break :init desc;
        });

        return .{
            .gpa = gpa,
            .gpu_image = spritesheet.image,
            .gpu_view = view,
            .gpu_sampler = sampler,
            .gpu_color_buffer = spritesheet.color_buffer,
            .gpu_color_buffer_view = color_buffer_view,
            .gpu_pipeline = pipeline,
        };
    }

    /// Frees the queue.
    ///
    /// The queue should not be used after calling this function.
    pub fn deinit(self: *Queue) void {
        self.command_buffer.deinit(self.gpa);
        self.vertex_buffer.deinit(self.gpa);
        sokol.gfx.destroyBuffer(self.gpu_vertex_buffer);
        sokol.gfx.destroyImage(self.gpu_image);
        sokol.gfx.destroyView(self.gpu_view);
        sokol.gfx.destroySampler(self.gpu_sampler);
        sokol.gfx.destroyBuffer(self.gpu_color_buffer);
        sokol.gfx.destroyView(self.gpu_color_buffer_view);
        sokol.gfx.destroyPipeline(self.gpu_pipeline);
    }

    /// Queues the given vertices to be drawn.
    pub fn draw(self: *Queue, vertices: []const Vertex) void {
        if (self.vertex_buffer.items.len +| vertices.len > std.math.maxInt(u32)) {
            self.queueError(error.OutOfMemory);
            return;
        }

        self.vertex_buffer.appendSlice(self.gpa, vertices) catch |err| {
            self.queueError(err);
            return;
        };

        if (self.command_buffer.lastPtr()) |last_cmd|
            if (last_cmd.* == .draw) {
                last_cmd.draw += @intCast(vertices.len);
                return;
            };
        self.command_buffer.append(self.gpa, .{ .draw = @intCast(vertices.len) }) catch |err|
            self.queueError(err);
    }

    /// Draws the given slice of the spritesheet with `pos` at its top-left
    /// corner.
    pub fn drawSlice(self: *Queue, src: math.Rect(u8), pos: math.Vec2(i32)) void {
        self.drawSliceStretch(src, .{ .x = pos.x, .y = pos.y, .w = src.w, .h = src.h });
    }

    /// Draws the given slice of the spritesheet stretched to fill `dst`.
    pub fn drawSliceStretch(self: *Queue, src: math.Rect(u8), dst: math.Rect(i32)) void {
        const vertices: [4]Vertex = .{ .{
            .x = @floatFromInt(dst.x),
            .y = @floatFromInt(dst.y),
            .u = src.x,
            .v = src.y,
        }, .{
            .x = @floatFromInt(dst.x + dst.w),
            .y = @floatFromInt(dst.y),
            .u = src.x + src.w,
            .v = src.y,
        }, .{
            .x = @floatFromInt(dst.x),
            .y = @floatFromInt(dst.y + dst.h),
            .u = src.x,
            .v = src.y + src.h,
        }, .{
            .x = @floatFromInt(dst.x + dst.w),
            .y = @floatFromInt(dst.y + dst.h),
            .u = src.x + src.w,
            .v = src.y + src.h,
        } };
        self.draw(&.{ vertices[0], vertices[1], vertices[3], vertices[0], vertices[3], vertices[2] });
    }

    /// Draws the given slice of the spritesheet repeated to fill `dst`.
    pub fn drawSliceRepeat(self: *Queue, src: math.Rect(u8), dst: math.Rect(i32)) void {
        self.command_buffer.ensureUnusedCapacity(self.gpa, 8) catch |err| {
            self.queueError(err);
            return;
        };

        self.command_buffer.appendAssumeCapacity(.{ .enable_repeat = src });
        // TODO: there's no real reason the dimensions of `dst` must be within
        // `u8` range other than the fact that the public api wants dimensions
        // in that range. define a private function to avoid this?
        self.drawSliceStretch(.{ .x = src.x, .y = src.y, .w = @intCast(dst.w), .h = @intCast(dst.h) }, dst);
        self.command_buffer.appendAssumeCapacity(.disable_repeat);
    }

    /// Draws the given slice of the spritesheet stretched to fill `dst` while
    /// preserving the size of its borders.
    pub fn drawSlice9Patch(self: *Queue, src: math.Rect(u8), border: math.Sides(u8), dst: math.Rect(i32)) void {
        const SlicePair = struct {
            src: struct { off: u8, len: u8 },
            dst: struct { off: i32, len: i32 },
        };

        const h_slices: [3]SlicePair = .{ .{
            .src = .{ .off = src.x, .len = border.left },
            .dst = .{ .off = dst.x, .len = border.left },
        }, .{
            .src = .{ .off = src.x + border.left, .len = src.w - border.left - border.right },
            .dst = .{ .off = dst.x + border.left, .len = dst.w - border.left - border.right },
        }, .{
            .src = .{ .off = src.x + src.w - border.right, .len = border.right },
            .dst = .{ .off = dst.x + dst.w - border.right, .len = border.right },
        } };
        const v_slices: [3]SlicePair = .{ .{
            .src = .{ .off = src.y, .len = border.top },
            .dst = .{ .off = dst.y, .len = border.top },
        }, .{
            .src = .{ .off = src.y + border.top, .len = src.h - border.top - border.bottom },
            .dst = .{ .off = dst.y + border.top, .len = dst.h - border.top - border.bottom },
        }, .{
            .src = .{ .off = src.y + src.h - border.bottom, .len = border.bottom },
            .dst = .{ .off = dst.y + dst.h - border.bottom, .len = border.bottom },
        } };

        for (h_slices) |h_slice|
            for (v_slices) |v_slice|
                self.drawSliceStretch(.{
                    .x = h_slice.src.off,
                    .y = v_slice.src.off,
                    .w = h_slice.src.len,
                    .h = v_slice.src.len,
                }, .{
                    .x = h_slice.dst.off,
                    .y = v_slice.dst.off,
                    .w = h_slice.dst.len,
                    .h = v_slice.dst.len,
                });
    }

    /// Draws the given sprite with `pos` at its top-left corner.
    pub fn drawSprite(self: *Queue, spr: Sprite, pos: math.Vec2(i32)) void {
        self.drawSlice(spr.info().rect, pos);
    }

    /// Draws the given sprite stretched to fill `dst`.
    pub fn drawSpriteStretch(self: *Queue, spr: Sprite, dst: math.Rect(i32)) void {
        self.drawSliceStretch(spr.info().rect, dst);
    }

    /// Draws the given sprite repeated to fill `dst`.
    pub fn drawSpriteRepeat(self: *Queue, spr: Sprite, dst: math.Rect(i32)) void {
        self.drawSliceRepeat(spr.info().rect, dst);
    }

    /// Draws the given sprite stretched to fill `dst` while preserving the size
    /// of its borders.
    pub fn drawSprite9Patch(self: *Queue, spr: Sprite, dst: math.Rect(i32)) void {
        const info = spr.info();
        self.drawSlice9Patch(info.rect, info.border, dst);
    }

    /// Draws the given string with `pos` at its top-left corner.
    pub fn drawText(self: *Queue, text: []const u8, pos: math.Vec2(i32)) void {
        var x = pos.x;

        for (text) |char| {
            const spr: Sprite = switch (char) {
                '!'...'~' => @fromBackingInt(@intCast(char - '!' + @backingInt(Sprite.font_exclamation))),
                ' ' => {
                    x += 3;
                    continue;
                },

                else => continue,
            };

            const spr_rect = spr.info().rect;
            self.drawSlice(spr_rect, .{ .x = x, .y = pos.y });
            x += spr_rect.w - 1;
        }
    }

    /// Sets the color at `index` in the palette to `color`.
    pub fn recolor(self: *Queue, pairs: []const struct { Color.Index, Color }) void {
        self.command_buffer.ensureUnusedCapacity(self.gpa, pairs.len + 1) catch |err|
            self.queueError(err);
        for (pairs) |pair|
            self.command_buffer.appendAssumeCapacity(.{ .recolor = .{ .index = pair[0], .color = pair[1] } });
        self.command_buffer.appendAssumeCapacity(.apply_palette);
    }

    /// Resets the palette to its initial state.
    pub fn resetPalette(self: *Queue) void {
        self.command_buffer.appendSlice(self.gpa, &.{ .reset_palette, .apply_palette }) catch |err|
            self.queueError(err);
    }

    /// Resets the palette to its initial state. Unlike `resetPalette`, the
    /// palette will not be visibly reset until the next call to `recolor` or
    /// `resetPalette`.
    pub fn resetPaletteNoApply(self: *Queue) void {
        self.command_buffer.append(self.gpa, .reset_palette) catch |err|
            self.queueError(err);
    }

    /// Sets the dithering mode used by subsequent drawing operations.
    pub fn setDither(self: *Queue, dither: Dither) void {
        self.command_buffer.append(self.gpa, .{ .dither = dither }) catch |err|
            self.queueError(err);
    }

    /// Clips subsequent drawing operations to the given rectangle.
    pub fn clip(self: *Queue, rect: math.Rect(i32)) void {
        self.command_buffer.append(self.gpa, .{ .clip = rect }) catch |err|
            self.queueError(err);
    }

    /// Ignores any previous clipping for subsequent drawing operations.
    pub fn unclip(self: *Queue) void {
        self.command_buffer.append(self.gpa, .unclip) catch |err|
            self.queueError(err);
    }

    /// Queues `err` to be returned on the next call to `flush`.
    fn queueError(self: *Queue, err: Error) void {
        @branchHint(.cold);
        self.pending_error = err;
    }

    /// Submits all queued operations to be rendered and clears the queue.
    pub fn flush(self: *Queue) !void {
        if (self.pending_error) |err| {
            @branchHint(.cold);
            self.pending_error = null;
            return err;
        }

        if (self.vertex_buffer.items.len > self.gpu_vertex_buffer_capacity) {
            self.gpu_vertex_buffer_capacity = @intCast(self.vertex_buffer.items.len);
            self.gpu_vertex_buffer = sokol.gfx.makeBuffer(.{
                .label = "vertex buffer",
                .size = self.gpu_vertex_buffer_capacity * @sizeOf(Vertex),
                .usage = .{ .vertex_buffer = true, .write_transient = true },
            });
        }
        if (self.vertex_buffer.items.len > 0)
            sokol.gfx.writeBufferTransient(.{
                .src = .{ .data = .{
                    .ptr = self.vertex_buffer.items.ptr,
                    .size = self.vertex_buffer.items.len * @sizeOf(Vertex),
                } },
                .dst = .{ .buffer = self.gpu_vertex_buffer },
            });

        sokol.gfx.beginPass(.{
            .swapchain = sokol.glue.swapchain(),
            .action = init: {
                var pass_action: sokol.gfx.PassAction = .{};
                pass_action.colors[0].load_action = .CLEAR;
                pass_action.colors[0].clear_value = .{ .r = 0.0196, .g = 0.0157, .b = 0.0118, .a = 1 };
                break :init pass_action;
            },
        });

        sokol.gfx.applyPipeline(self.gpu_pipeline);

        var bindings: sokol.gfx.Bindings = .{};
        bindings.vertex_buffers[0] = self.gpu_vertex_buffer;
        bindings.views[shd.VIEW_tex] = self.gpu_view;
        bindings.samplers[shd.SMP_smp] = self.gpu_sampler;
        bindings.views[shd.VIEW_color_buffer] = self.gpu_color_buffer_view;
        sokol.gfx.applyBindings(bindings);

        const default_palette = comptime init: {
            var default_palette: [17][4]i32 = undefined;
            for (&default_palette, 0..) |*entry, i|
                entry[0] = @intCast(i);
            break :init default_palette;
        };
        var palette = default_palette;

        sokol.gfx.applyUniforms(shd.UB_scale_uniform, .{
            .ptr = &shd.ScaleUniform{ .scale = .{ scale / sokol.app.widthf(), scale / sokol.app.heightf() } },
            .size = @sizeOf(shd.ScaleUniform),
        });
        sokol.gfx.applyUniforms(shd.UB_repeat_uniform, .{
            .ptr = &shd.RepeatUniform{ .repeat_offset = .{ 0, 0 }, .repeat_size = .{ 255, 255 } },
            .size = @sizeOf(shd.RepeatUniform),
        });
        sokol.gfx.applyUniforms(shd.UB_palette_uniform, .{
            .ptr = &shd.PaletteUniform{ .palette = palette },
            .size = @sizeOf(shd.PaletteUniform),
        });
        sokol.gfx.applyUniforms(shd.UB_dither_uniform, .{
            .ptr = &shd.DitherUniform{ .dither_bitmask = @backingInt(Dither.full) },
            .size = @sizeOf(shd.DitherUniform),
        });

        var vtx_i: u32 = 0;
        for (self.command_buffer.items) |command|
            switch (command) {
                .draw => |vtx_count| {
                    sokol.gfx.draw(vtx_i, vtx_count, 1);
                    vtx_i += vtx_count;
                },

                .enable_repeat => |rect| {
                    sokol.gfx.applyUniforms(shd.UB_repeat_uniform, .{
                        .ptr = &shd.RepeatUniform{ .repeat_offset = .{ rect.x, rect.y }, .repeat_size = .{ rect.w, rect.h } },
                        .size = @sizeOf(shd.RepeatUniform),
                    });
                },

                .disable_repeat => {
                    sokol.gfx.applyUniforms(shd.UB_repeat_uniform, .{
                        .ptr = &shd.RepeatUniform{ .repeat_offset = .{ 0, 0 }, .repeat_size = .{ 255, 255 } },
                        .size = @sizeOf(shd.RepeatUniform),
                    });
                },

                .recolor => |args| {
                    palette[@backingInt(args.index)][0] = @backingInt(args.color);
                },

                .reset_palette => {
                    palette = default_palette;
                },

                .apply_palette => {
                    sokol.gfx.applyUniforms(shd.UB_palette_uniform, .{
                        .ptr = &palette,
                        .size = @sizeOf(@TypeOf(palette)),
                    });
                },

                .dither => |dither| {
                    sokol.gfx.applyUniforms(shd.UB_dither_uniform, .{
                        .ptr = &shd.DitherUniform{ .dither_bitmask = @as(i32, @backingInt(dither)) },
                        .size = @sizeOf(shd.DitherUniform),
                    });
                },

                .clip => |rect| {
                    sokol.gfx.applyScissorRect(
                        rect.x * scale,
                        rect.y * scale,
                        rect.w * scale,
                        rect.h * scale,
                        true,
                    );
                },

                .unclip => {
                    sokol.gfx.applyScissorRect(
                        0,
                        0,
                        sokol.app.width(),
                        sokol.app.height(),
                        true,
                    );
                },
            };

        if (loop.isDebugUiEnabled())
            sokol.imgui.draw();

        sokol.gfx.endPass();
        sokol.gfx.commit();

        self.command_buffer.clearRetainingCapacity();
        self.vertex_buffer.clearRetainingCapacity();
    }
};

/// Predefined slices of the spritesheet.
///
/// The order of `font_*` fields is significant; they should be enumerated in
/// the same order as their corresponding characters so that converting from one
/// to the other can be optimized.
pub const Sprite = enum {
    blank,

    panel,
    panel_hover,
    panel_square,
    panel_inset,
    outline,
    window,
    window_close_button,
    window_close_button_hover,

    dither_1,
    dither_2,
    dither_3,

    cursor_normal,
    cursor_pointer,
    cursor_ibeam,
    cursor_grab,
    cursor_grabbing,
    cursor_resize_left,
    cursor_resize_right,
    cursor_resize_up,
    cursor_resize_down,
    cursor_resize_horizontal,
    cursor_resize_vertical,

    icon_melody,
    icon_audio,
    icon_modulation,
    icon_search,
    icon_add,

    section,
    section_hover,
    timeline_ticks,
    piano_key_black,
    piano_key_white,

    font_exclamation,
    font_quote,
    font_hash,
    font_dollar,
    font_percent,
    font_ampersand,
    font_apostrophe,
    font_lparen,
    font_rparen,
    font_asterisk,
    font_plus,
    font_comma,
    font_minus,
    font_period,
    font_slash,
    font_0,
    font_1,
    font_2,
    font_3,
    font_4,
    font_5,
    font_6,
    font_7,
    font_8,
    font_9,
    font_colon,
    font_semicolon,
    font_less,
    font_equals,
    font_greater,
    font_question,
    font_at,
    font_A,
    font_B,
    font_C,
    font_D,
    font_E,
    font_F,
    font_G,
    font_H,
    font_I,
    font_J,
    font_K,
    font_L,
    font_M,
    font_N,
    font_O,
    font_P,
    font_Q,
    font_R,
    font_S,
    font_T,
    font_U,
    font_V,
    font_W,
    font_X,
    font_Y,
    font_Z,
    font_lbracket,
    font_backslash,
    font_rbracket,
    font_caret,
    font_underscore,
    font_backtick,
    font_a,
    font_b,
    font_c,
    font_d,
    font_e,
    font_f,
    font_g,
    font_h,
    font_i,
    font_j,
    font_k,
    font_l,
    font_m,
    font_n,
    font_o,
    font_p,
    font_q,
    font_r,
    font_s,
    font_t,
    font_u,
    font_v,
    font_w,
    font_x,
    font_y,
    font_z,
    font_lbrace,
    font_pipe,
    font_rbrace,
    font_tilde,

    dbg_ui_flag_border,

    const info_array: std.EnumArray(Sprite, Info) = .init(@import("spr"));

    /// A description of a sprite.
    const Info = struct {
        rect: math.Rect(u8),
        border: math.Sides(u8),
    };

    /// Returns a description of `sprite`.
    pub fn info(sprite: Sprite) Info {
        return info_array.get(sprite);
    }
};

pub const Color = enum {
    transparent,
    black,
    navy,
    dark_brown,
    light_brown,
    dark_yellow,
    light_yellow,
    white,
    light_blue,
    light_green,
    dark_blue,
    dark_green,
    dark_gray,
    dark_red,
    purple,
    light_gray,
    light_red,

    pub const Index = enum(u8) {
        _,

        /// Returns the index of `color` in the default palette map.
        pub fn default(color: Color) Index {
            return @fromBackingInt(@backingInt(color));
        }
    };
};

/// A dithering mode.
pub const Dither = enum(u4) {
    empty = 0b0000,
    quarter_full = 0b1000,
    half = 0b1001,
    quarter_empty = 0b1101,
    /// No dithering is applied.
    full = 0b1111,
};

/// Returns the width of the rendering viewport, in pixels.
pub fn width() i32 {
    return @divTrunc(sokol.app.width(), scale);
}

/// Returns the height of the rendering viewport, in pixels.
pub fn height() i32 {
    return @divTrunc(sokol.app.height(), scale);
}

/// Loads the spritesheet.
fn loadSpritesheet(gpa: std.mem.Allocator, io: std.Io) !struct {
    image: sokol.gfx.Image,
    color_buffer: sokol.gfx.Buffer,
} {
    const exe_dir_path = try std.process.executableDirPathAlloc(io, gpa);
    defer gpa.free(exe_dir_path);
    const pkg_dir = try std.Io.Dir.openDirAbsolute(io, std.fs.path.dirname(exe_dir_path) orelse exe_dir_path, .{});
    defer pkg_dir.close(io);

    const file = try pkg_dir.openFile(io, "res/spr.aseprite", .{});
    defer file.close(io);
    var file_buf: [32]u8 = undefined;
    var file_reader = file.reader(io, &file_buf);

    const img = try ase.read(&file_reader.interface, gpa, .{ .read_data = true, .read_palette = true });
    defer gpa.free(img.data);
    defer gpa.free(img.palette);

    const gpu_image = sokol.gfx.makeImage(.{
        .label = "spritesheet",
        .type = ._2D,
        .pixel_format = .R8,
        .width = img.width,
        .height = img.height,
        .data = .{ .ptr = img.data.ptr, .size = img.data.len },
    });

    var colors: [17][4]f32 = undefined;
    for (&colors, img.palette) |*color_f32, color_u8| {
        color_f32[0] = @as(f32, color_u8.r) / 255;
        color_f32[1] = @as(f32, color_u8.g) / 255;
        color_f32[2] = @as(f32, color_u8.b) / 255;
        color_f32[3] = @as(f32, color_u8.a) / 255;
    }

    const gpu_colors = sokol.gfx.makeBuffer(.{
        .label = "palette",
        .size = @sizeOf(@TypeOf(colors)),
        .usage = .{ .storage_buffer = true },
        .data = .{ .ptr = &colors, .size = @sizeOf(@TypeOf(colors)) },
    });

    return .{ .image = gpu_image, .color_buffer = gpu_colors };
}
