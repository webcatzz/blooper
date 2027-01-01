//! Application interface.
//!
//! Implements callbacks called by `core.loop.run`.

const core = @import("core");
const Ctx = @import("Ctx.zig");
const math = @import("math");
const PianoRoll = @import("ui/PianoRoll.zig");
const std = @import("std");
const sync = @import("sync");
const Synth = @import("Synth");
const Timeline = @import("ui/Timeline.zig");
const Ui = @import("Ui.zig");

const App = @This();

/// Application state.
ctx: Ctx,
/// User interface.
ui: Ui,

/// An audio synthesizer used to play tracks. Runs in the audio thread.
synth: Synth,
/// Used for communicating from the main thread to the synth.
synth_inbox: sync.SpscQueue(SynthMessage),

piano_roll: PianoRoll = .{},
timeline: Timeline = .{},

/// A message that may be passed from the main thread to the synth.
const SynthMessage = union(enum) {
    play: Synth.Track,
    stop,
};

/// Initializes the app.
pub fn init(gpa: std.mem.Allocator, io: std.Io) !App {
    var ctx: Ctx = try .init(gpa);
    errdefer ctx.deinit();

    var ui: Ui = try .init(gpa, io);
    errdefer ui.deinit();

    var synth: Synth = try .init(gpa);
    errdefer synth.deinit(gpa);

    var synth_inbox: sync.SpscQueue(SynthMessage) = try .initCapacity(gpa, 32);
    errdefer synth_inbox.deinit(gpa);

    return .{
        .ctx = ctx,
        .ui = ui,
        .synth = synth,
        .synth_inbox = synth_inbox,
    };
}

/// Frees the app.
pub fn deinit(self: *App) void {
    for (self.synth_inbox.slices()) |slice|
        for (slice) |*message|
            switch (message.*) {
                .play => |*sequence| sequence.deinit(self.ctx.gpa),
                else => {},
            };
    self.synth_inbox.deinit(self.ctx.gpa);
    self.synth.deinit(self.ctx.gpa);

    self.timeline.deinit(self.ctx.gpa);
    self.piano_roll.deinit(self.ctx.gpa);

    self.ui.deinit();
    self.ctx.deinit();
}

/// Updates the app's state over time.
pub fn iter(self: *App) !void {
    // Handles application events

    while (self.ctx.receive()) |event|
        switch (event) {
            .timeline_section_selected => |coords| {
                self.piano_roll.switchPattern(self.ctx.edit
                    .channels.items[coords.channel_index]
                    .sections.items[coords.section_index]
                    .data.melody.pattern_id);
            },

            .timeline_section_deselected => {
                self.piano_roll.switchPattern(null);
            },
        };

    // Draws UI

    const rect: math.Rect(i32) = .{ .w = core.render.width(), .h = core.render.height() };

    self.ui.clear();

    const piano_roll_rect, const timeline_rect = rect.split(.y, @divTrunc(rect.h * 2, 3));
    self.piano_roll.draw(&self.ui, &self.ctx, piano_roll_rect);
    self.timeline.draw(&self.ui, &self.ctx, timeline_rect);

    try self.ui.flush();
}

/// Updates the app's state in response to input.
pub fn respond(self: *App, comptime event_type: core.input.Event.Type, event: core.input.Event.of(event_type)) !void {
    self.ui.input.record(event_type, event);

    if (event_type == .button)
        if (self.ui.input.wasJustActivated(.quit)) {
            core.loop.quit();
            return;
        } else if (self.ui.input.wasJustActivated(.toggle_synth)) {
            if (self.ctx.is_synth_playing)
                try self.synth_inbox.push(.stop)
            else {
                const sequence = try self.ctx.edit.compile(self.ctx.gpa);
                try self.synth_inbox.push(.{ .play = sequence });
            }
            self.ctx.is_synth_playing = !self.ctx.is_synth_playing;
        };

    try self.ui.respond(&self.ctx);
}

/// Streams audio.
pub fn stream(self: *App, buffer: [*]f32, frame_count: u32, channel_count: u32) !void {
    while (self.synth_inbox.pop()) |message|
        switch (message) {
            .play => |track| {
                self.synth.track.deinit(self.ctx.gpa);
                self.synth.track = track;
                self.synth.is_paused = false;
                self.synth.reset();
            },
            .stop => {
                self.synth.is_paused = true;
                self.synth.reset();
            },
        };

    @memset(buffer[0 .. frame_count * channel_count], 0);
    try self.synth.iter(self.ctx.gpa, .{ .ptr = buffer, .frame_count = frame_count, .channel_count = channel_count }, core.audio.sampleRate());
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
