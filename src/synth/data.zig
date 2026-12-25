const std = @import("std");

/// A list of instructions.
pub const Sequence = struct {
    events: std.ArrayList(Event),

    pub const empty: Sequence = .{ .events = .empty };

    pub fn deinit(self: *Sequence, gpa: std.mem.Allocator) void {
        self.events.deinit(gpa);
    }

    /// Splits the event at `index` such that `instruction` occurs after `delay`
    pub fn split(self: *Sequence, gpa: std.mem.Allocator, index: usize, delay: u32, instruction: Instruction) void {
        std.debug.assert(index <= self.events.items.len);

        const existing_delay = &self.events.items[index].delay;
        if (index == self.events.items.len)
            self.events.append(gpa, .{ .delay = delay, .instruction = instruction })
        else if (delay < existing_delay) {
            existing_delay.* -= delay;
            self.events.insert(gpa, index, .{ .delay = delay, .instruction = instruction });
        } else {
            self.events.insert(gpa, index + 1, .{ .delay = delay - existing_delay.*, .instruction = instruction });
        }
    }
};

pub const Event = struct {
    /// The duration since the last event, in ticks.
    delay: u32,
    instruction: Instruction,
};

pub const Instruction = union(enum) {
    start_note: u7,
    end_note: u7,
};

pub const NoteId = enum(u8) { _ };
