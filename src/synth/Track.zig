const std = @import("std");

/// The speed at which the track should be played, in ticks-per-second.
tempo: u16,
sequence: Sequence,

pub const empty: @This() = .{
    .tempo = 0,
    .sequence = .empty,
};

/// A list of instructions.
pub const Sequence = struct {
    events: std.ArrayList(Event),

    /// An sequence with no events.
    pub const empty: Sequence = .{ .events = .empty };

    /// Frees the sequence.
    ///
    /// The sequence should not be used after calling this function.
    pub fn deinit(self: *Sequence, gpa: std.mem.Allocator) void {
        self.events.deinit(gpa);
    }
};

pub const Event = struct {
    tick: u64,
    instruction: Instruction,
};

pub const Instruction = union(enum) {
    start_note: u7,
    end_note: u7,
};

/// Frees the track.
///
/// The track should not be used after calling this function.
pub fn deinit(self: *@This(), gpa: std.mem.Allocator) void {
    self.sequence.deinit(gpa);
}
