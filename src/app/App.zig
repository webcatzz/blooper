//! Application harness.
//!
//! Defines the callbacks called by `loop.run`.

const action = @import("action.zig");
const core = @import("core");
const Ctx = @import("Ctx.zig");
const Edit = @import("Edit.zig");
const math = @import("math");
const PianoRoll = @import("ui/PianoRoll.zig");
const std = @import("std");
const Timeline = @import("ui/Timeline.zig");
const Ui = @import("Ui.zig");

const App = @This();

/// Application state.
ctx: Ctx,
/// UI state.
ui: Ui,
/// An intermediary buffer used to synthesize audio.
synth_buf: []f32,

/// Piano roll state.
piano_roll: PianoRoll = .{},
/// Timeline state.
timeline: Timeline = .{},

/// Initializes the app.
pub fn init(gpa: std.mem.Allocator, io: std.Io) !App {
    var ctx: Ctx = try .init(gpa);
    errdefer ctx.deinit();

    var ui: Ui = try .init(gpa, io);
    errdefer ui.deinit();

    const synth_buf = try gpa.alloc(f32, 1024);
    errdefer gpa.free(synth_buf);

    return .{
        .ui = ui,
        .ctx = ctx,
        .synth_buf = synth_buf,
    };
}

/// Frees the app.
pub fn deinit(self: *App) void {
    self.ctx.gpa.free(self.synth_buf);
    self.ctx.deinit();
    self.ui.deinit();
    self.* = undefined;
}

/// Updates the app's state over time.
pub fn iter(self: *App) !void {
    switch (self.timeline.sel) {
        .sect, .sect_start, .sect_end => |section_coords| {
            self.piano_roll.switchPattern(self.ctx.edit
                .channels.items[section_coords.channel_index]
                .sections.items[section_coords.section_index]
                .data.pattern_id);
        },

        else => {},
    }

    // Draws UI

    const rect: math.Rect(i32) = .{ .w = core.render.width(), .h = core.render.height() };

    self.ui.clear();

    const piano_roll_rect, const timeline_rect = rect.split(.y, @divTrunc(rect.h * 2, 3));
    self.piano_roll.draw(&self.ui, self.ctx, piano_roll_rect);
    self.timeline.draw(&self.ui, self.ctx, timeline_rect);

    try self.ui.flush();

    // Streams audio

    // if (self.ctx.is_playing) {
    //     std.debug.assert(core.audio.channelCount() == 1);
    //     const buf = self.synth_buf[0..@min(core.audio.framesNeeded(), self.synth_buf.len)];
    //     if (buf.len == 0) return;

    //     @memset(buf, 0);
    //     try self.ctx.synth.run(self.ctx.gpa, self.ctx.edit.track, core.audio.sampleRate(), buf);
    //     _ = core.audio.push(buf.ptr, @intCast(buf.len));
    // }
}

/// Updates the app's state in response to input.
pub fn respond(self: *App, comptime event_type: core.input.Event.Type, event: core.input.Event.of(event_type)) !void {
    self.ui.input.record(event_type, event);

    if (event_type == .button)
        if (self.ui.input.wasJustActivated(.quit)) {
            core.loop.quit();
            return;
        } else if (self.ui.input.wasJustActivated(.toggle_synth)) {
            self.ctx.is_synth_playing = !self.ctx.is_synth_playing;
            if (self.ctx.is_synth_playing) {
                const sequence = try self.ctx.edit.compile(self.ctx.gpa);
                try self.synth_inbox.push(.{ .play = sequence });
            } else {
                try self.synth_inbox.push(.stop);
        };

    try self.ui.respond(&self.ctx);
}

/// Streams audio.
pub fn stream(self: *App, buffer: [*]f32, frame_count: u32, channel_count: u32) !void {
    _ = self;
    @memset(buffer[0 .. frame_count * channel_count], 0);
}

pub fn iterDebugUi(self: *App) !void {
    const ig = @import("imgui");
    const sokol = @import("sokol");

    _ = ig.igBeginMainMenuBar();

    sokol.appimgui.drawMenu("sokol-app");
    sokol.gfximgui.drawMenu("sokol-gfx");

    if (ig.igBeginMenu("ui")) {
        _ = ig.igMenuItemBoolPtr("draw input regions", "", @ptrCast(@constCast(&self.ui.draw_flags)), true);

        ig.igEndMenu();
    }

    ig.igEndMainMenuBar();
}
