//! An immediate-mode UI system.
//!
//! The system works in two phases:
//!
//! 1. The drawing phase. UI elements are added using draw calls like `panel`
//!    and `addButton`. Elements that respond to input flag their regions with
//!    `flag`, and the user may flag arbitrary regions as well.
//! 2. The input phase. All flagged regions that intersect the cursor position
//!    have their callbacks called.

const action = @import("action.zig");
const builtin = @import("builtin");
const core = @import("core");
const Ctx = @import("Ctx.zig");
const math = @import("math");
const opts = @import("opts");
const std = @import("std");
const Timeline = @import("ui/Timeline.zig");

const Ui = @This();

/// A stack of active clipping rectangles.
clip_stack: std.ArrayList(math.Rect(i32)) = .empty,
/// Instructions for rendering the UI.
queue: core.render.Queue,

/// Regions listening for input.
input_regions: std.MultiArrayList(InputRegion) = .empty,
/// Recorded input state.
input: action.State = .{},

/// If `true`, input regions should be outlined.
draw_flags: bool = false,

pub const field_height = 8;
pub const field_text_x_inset = 2;

/// A rectangular region with an associated input callback.
const InputRegion = struct {
    rect: math.Rect(i32),
    callback: InputCallback,
};

/// An input callback.
const InputCallback = struct {
    /// A type-erased pointer to an external context.
    ctx: *anyopaque,
    /// A pointer to the callback implementation. `ctx` is passed as its first
    /// argument.
    f: *const fn (*anyopaque, action.State, *Ctx, math.Rect(i32)) error{ IndexOverflow, OutOfMemory }!void,

    /// A no-op callback.
    pub const noop: InputCallback = .wrap(struct {
        fn noop(_: *anyopaque, _: action.State, _: *Ctx, _: math.Rect(i32)) !void {}
    }.noop);

    /// Wraps the given function in a callback, without external context.
    pub fn wrap(f: fn (*void, action.State, *Ctx, math.Rect(i32)) error{ IndexOverflow, OutOfMemory }!void) InputCallback {
        return .{
            .ctx = undefined,
            .f = &struct {
                fn wrapper(_: *anyopaque, b: action.State, c: *Ctx, d: math.Rect(i32)) !void {
                    return f(undefined, b, c, d);
                }
            }.wrapper,
        };
    }

    /// Wraps the given context and function in a callback.
    pub fn with(ctx: anytype, f: fn (@TypeOf(ctx), action.State, *Ctx, math.Rect(i32)) error{ IndexOverflow, OutOfMemory }!void) InputCallback {
        return .{
            .ctx = ctx,
            .f = &struct {
                fn wrapper(a: *anyopaque, b: action.State, c: *Ctx, d: math.Rect(i32)) !void {
                    return f(@ptrCast(@alignCast(a)), b, c, d);
                }
            }.wrapper,
        };
    }

    /// Calls the callback.
    pub fn call(self: InputCallback, input: action.State, app_ctx: *Ctx, rect: math.Rect(i32)) !void {
        return self.f(self.ctx, input, app_ctx, rect);
    }
};

pub fn init(gpa: std.mem.Allocator, io: std.Io) !Ui {
    const queue: core.render.Queue = try .init(gpa, io);
    errdefer queue.deinit();

    return .{
        .queue = queue,
    };
}

/// Frees the UI system.
///
/// The UI should not be used after calling this function.
pub fn deinit(ui: *Ui) void {
    ui.clip_stack.deinit(ui.queue.gpa);
    ui.input_regions.deinit(ui.queue.gpa);
    ui.queue.deinit();
}

/// Clears all input regions.
///
/// Rendering state can be reset by calling `flush`.
pub fn clear(ui: *Ui) void {
    ui.input_regions.clearRetainingCapacity();
}

pub fn button(self: *Ui, options: struct {
    icon: core.render.Sprite,
    x: i32,
    y: i32,
}) !void {
    const height = 8;
    const text_x_offset = 2;

    const rect: math.Rect(i32) = .{ .x = options.x, .y = options.y, .w = options.width, .h = height };

    if (rect.contains(self.input.cursor_pos))
        self.queue.recolor(&.{ .{ .default(.transparent), .navy }, .{ .default(.navy), .dark_gray } });
    self.queue.drawSprite9Patch(.panel, rect);
    self.queue.resetPaletteNoApply();

    if (options.text.len == 0 or options.is_disabled)
        self.queue.recolor(&.{
            .{ .default(.navy), .navy },
            .{ .default(.white), .light_gray },
            .{ .default(.light_gray), .dark_gray },
        });
    self.queue.drawText(if (options.text.len > 0) options.text else options.placeholder, .{ .x = rect.x + text_x_offset, .y = rect.y });

    self.queue.resetPalette();

    try self.flag(rect, options.callback);
}

pub fn field(ui: *Ui, options: struct {
    text: []const u8,
    placeholder: []const u8 = &.{},
    is_disabled: bool = false,
    x: i32,
    y: i32,
    width: i32,
}) !void {
    const rect: math.Rect(i32) = .{ .x = options.x, .y = options.y, .w = options.width, .h = field_height };

    ui.queue.drawSprite9Patch(if (ui.isHovered(rect)) .panel_hover else .panel, rect);

    if (options.text.len == 0 or options.is_disabled)
        ui.queue.recolor(&.{
            .{ .default(.white), .light_gray },
            .{ .default(.light_gray), .dark_gray },
        });
    ui.queue.drawText(if (options.text.len > 0) options.text else options.placeholder, .{ .x = rect.x + field_text_x_inset, .y = rect.y });

    ui.queue.resetPalette();
}

/// Clips subsequent drawing operations to the given rectangle.
pub fn clip(ui: *Ui, rect: math.Rect(i32)) !void {
    var intersection = rect;
    if (ui.clip_stack.last()) |last_rect|
        intersection = intersection.intersect(last_rect);

    try ui.clip_stack.append(ui.queue.gpa, intersection);
    ui.queue.clip(intersection);
}

/// Pops the last clipping rectangle.
pub fn unclip(ui: *Ui) void {
    _ = ui.clip_stack.pop();
    if (ui.clip_stack.last()) |rect|
        ui.queue.clip(rect)
    else
        ui.queue.unclip();
}

/// Renders the UI and resets rendering state for the next frame.
///
/// Input regions can be reset by calling `clear`.
pub fn flush(ui: *Ui) !void {
    ui.clip_stack.clearRetainingCapacity();

    if (opts.dev and ui.draw_flags)
        for (ui.input_regions.items(.rect)) |rect|
            ui.queue.drawSprite9Patch(.dbg_ui_flag_border, rect);

    try ui.queue.flush();
}

/// Returns `true` if the cursor is within `rect`.
pub fn isHovered(ui: Ui, rect: math.Rect(i32)) bool {
    return rect.contains(ui.input.cursor_pos);
}

/// Adds an input region.
///
/// `callback` will be called to respond to input within `rect`. It should
/// remain valid until the next call to `clear`; in particular, the callback
/// context should not be moved or modified in any way that would invalidate the
/// `callback.ctx` pointer.
pub fn flag(ui: *Ui, rect: math.Rect(i32), callback: InputCallback) !void {
    try ui.input_regions.append(ui.queue.gpa, .{ .rect = rect, .callback = callback });
}

/// Responds to the most recently recorded input event.
///
/// You may want to call this after calling `ui.input.record`.
pub fn respond(ui: *Ui, ctx: *Ctx) !void {
    if (opts.dev and ui.input.wasJustActivated(.toggle_draw_ui_flags))
        ui.draw_flags = !ui.draw_flags;

    const rects: []math.Rect(i32) = ui.input_regions.items(.rect);
    var i = rects.len - 1;
    while (true) {
        if (ui.isHovered(rects[i])) {
            try ui.input_regions.items(.callback)[i].call(ui.input, ctx, rects[i]);
            break;
        }
        if (i == 0) break;
        i -= 1;
    }
}
