//! Application state.

const Edit = @import("Edit.zig");
const std = @import("std");

/// The current track.
edit: Edit,
/// If `true`, `synth` is playing the track in `edit`.
is_synth_playing: bool = false,

gpa: std.mem.Allocator,

/// Returns a new context.
///
/// The context is owned by the caller and should be freed by calling `deinit`.
pub fn init(gpa: std.mem.Allocator) !@This() {
    var edit: Edit = try .init(gpa);
    errdefer edit.deinit();

    return .{
        .edit = edit,
        .gpa = gpa,
    };
}

/// Frees the context.
///
/// The context should not be used after calling this function.
pub fn deinit(self: *@This()) void {
    self.edit.deinit();
}
