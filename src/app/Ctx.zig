//! Application state.

const action = @import("action.zig");
const Edit = @import("Edit.zig");
const std = @import("std");
const synth_mod = @import("synth");

const Ctx = @This();

/// The currently edited track.
edit: Edit,
/// A synthesizer used to play tracks.
synth: synth_mod.Synth = .{},
/// If `true`, `synth` should play the track in `edit`.
is_playing: bool = false,

gpa: std.mem.Allocator,

/// Returns a new context.
///
/// The context is owned by the caller and should be freed by calling `deinit`.
pub fn init(gpa: std.mem.Allocator) !Ctx {
    const edit: Edit = try .init(gpa);
    errdefer edit.deinit();

    return .{
        .edit = edit,
        .gpa = gpa,
    };
}

/// Frees the context.
///
/// The context should not be used after calling this function.
pub fn deinit(self: *Ctx) void {
    self.synth.deinit(self.gpa);
    self.edit.deinit();
    self.* = undefined;
}
