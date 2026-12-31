//! Application state.

const Edit = @import("Edit.zig");
const std = @import("std");

/// The current track.
edit: Edit,
/// Application events waiting to be processed.
events: std.Deque(Event) = .empty,
/// If `true`, `synth` is playing the track in `edit`.
is_synth_playing: bool = false,

gpa: std.mem.Allocator,

/// An application event.
const Event = union(enum) {
    timeline_section_selected: Edit.Section.Coords,
    timeline_section_deselected,
};

/// Returns a new context.
///
/// The context is owned by the caller and should be freed by calling `deinit`.
pub fn init(gpa: std.mem.Allocator) !@This() {
    var edit: Edit = try .init(gpa);
    errdefer edit.deinit();

    _ = try edit.insertChannel(0, .{});

    return .{
        .edit = edit,
        .gpa = gpa,
    };
}

/// Frees the context.
///
/// The context should not be used after calling this function.
pub fn deinit(self: *@This()) void {
    self.events.deinit(self.gpa);
    self.edit.deinit();
}

/// Queues `event` to be received.
pub fn notify(self: *@This(), event: Event) !void {
    try self.events.pushBack(self.gpa, event);
}

/// Returns the next queued event, or `null`.
pub fn receive(self: *@This()) ?Event {
    return self.events.popFront();
}
