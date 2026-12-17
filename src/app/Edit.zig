//! An editable track.

const std = @import("std");
const synth = @import("synth");

const Edit = @This();

tempo: u16 = 450,
chans: std.ArrayList(Channel) = .empty,

/// A stack of instructions for undoing recent changes.
undo_stack: std.ArrayList(Change),
/// A stack of instructions for redoing recently undone changes.
redo_stack: std.ArrayList(Change) = .empty,

/// The allocator used by the edit.
gpa: std.mem.Allocator,

pub const Channel = struct {
    name: std.ArrayList(u8) = .empty,
    is_muted: bool = false,
    sects: std.ArrayList(Section) = .empty,

    pub fn deinit(self: *Channel, gpa: std.mem.Allocator) void {
        self.name.deinit(gpa);
        self.sects.deinit(gpa);
    }

    /// Returns the index of the first section intersecting the given tick.
    pub fn partition(self: Channel, tick: u64) u16 {
        return @intCast(std.sort.partitionPoint(Section, self.sects.items, tick, struct {
            fn predicate(tick_: u64, sect: Section) bool {
                return sect.last_tick < tick_;
            }
        }.predicate));
    }
};

pub const Section = struct {
    first_tick: u64,
    last_tick: u64,

    pub fn duration(self: Section) u64 {
        return self.last_tick - self.first_tick;
    }
};

/// A discrete change.
pub const Change = union(enum) {
    insert_chan: struct { chan_i: u16, chan: Channel },
    remove_chan: struct { chan_i: u16 },

    insert_sect: struct { chan_i: u16, sect: Section },
    remove_sect: struct { chan_i: u16, sect_i: u16 },

    fn deinit(self: *Change, gpa: std.mem.Allocator) void {
        switch (self.*) {
            .insert_chan => self.insert_chan.chan.deinit(gpa),
        }
    }

    fn swap(self: *Change, edit: *Edit) !Change {
        _ = self;
        _ = edit;
        @panic("TODO");
    }

    /// Inserts an empty channel at `chan_i`.
    fn insertChannel(edit: *Edit, chan_i: u16, chan: Channel) !void {
        if (edit.chans.items.len >= std.math.maxInt(u16) - 1) {
            @branchHint(.cold);
            return error.IndexOverflow;
        }

        try edit.chans.insert(edit.gpa, chan_i, chan);
    }

    /// Removes the channel at `chan_i`.
    fn removeChannel(edit: *Edit, chan_i: u16) Channel {
        return edit.chans.orderedRemove(chan_i);
    }

    /// Inserts `sect` into the channel at `chan_i`. Returns its new index.
    fn insertSection(edit: *Edit, chan_i: u16, sect: Section) !u16 {
        const sects = &edit.chans.items[chan_i].sects;

        if (sects.items.len >= std.math.maxInt(u16) - 1) {
            @branchHint(.cold);
            return error.IndexOverflow;
        }

        const impl = struct {
            fn cmpSections(tick: u64, section: Section) bool {
                return tick > section.first_tick;
            }
        };

        const i: u16 = @intCast(std.sort.partitionPoint(Section, sects.items, sect.first_tick, impl.cmpSections));
        try sects.insert(edit.gpa, i, sect);
        return i;
    }

    /// Removes the section at `sect_i` from the channel at `chan_i`.
    fn removeSection(edit: *Edit, chan_i: u16, sect_i: u16) Section {
        return edit.chans.items[chan_i].sects.orderedRemove(sect_i);
    }
};

/// Returns a new edit.
///
/// The edit is owned by the caller and should be freed by calling `deinit`.
pub fn init(gpa: std.mem.Allocator) !Edit {
    const undo_stack: std.ArrayList(Change) = try .initCapacity(gpa, 64);
    errdefer undo_stack.deinit(gpa);

    return .{
        .undo_stack = undo_stack,
        .gpa = gpa,
    };
}

/// Frees the edit.
///
/// The edit should not be used after calling this function.
pub fn deinit(self: *Edit) void {
    for (self.chans.items) |*chan|
        chan.deinit(self.gpa);
    self.chans.deinit(self.gpa);

    for (self.undo_stack.items) |*change|
        switch (change.*) {
            .insert_chan => change.insert_chan.chan.deinit(self.gpa),
            else => {},
        };
    self.undo_stack.deinit(self.gpa);

    for (self.redo_stack.items) |*change|
        switch (change.*) {
            .insert_chan => change.insert_chan.chan.deinit(self.gpa),
            else => {},
        };
    self.redo_stack.deinit(self.gpa);

    self.* = undefined;
}

/// Inserts an empty channel at `chan_i`.
pub fn insertChannel(self: *Edit, chan_i: u16) !void {
    try Change.insertChannel(self, chan_i, .{});
}

/// Removes the channel at `chan_i`.
pub fn removeChannel(self: *Edit, chan_i: u16) void {
    Change.removeChannel(self, chan_i);
}

/// Inserts `sect` into the channel at `chan_i`. Returns its new index.
///
/// Note that the index is not stable and may change if the channel is modified.
pub fn insertSection(self: *Edit, chan_i: u16, sect: Section) !u16 {
    return try Change.insertSection(self, chan_i, sect);
}

/// Removes the section at `sect_i` from the channel at `chan_i`.
pub fn removeSection(self: *Edit, chan_i: u16, sect_i: u16) void {
    _ = Change.removeSection(self, chan_i, sect_i);
}

/// Pushes `change` onto the undo stack.
fn pushUndo(self: *Edit, change: Change) void {
    if (self.undo_stack.items.len == self.undo_stack.capacity)
        self.undo_stack.orderedRemove(0).deinit(self.gpa);

    try self.undo_stack.appendAssumeCapacity(change);
}

/// Pushes `change` onto the undo stack and clears the redo stack.
fn branch(self: *Edit, change: Change) !void {
    self.pushUndo(change);
    self.redo_stack.clearRetainingCapacity();
}

/// Undoes the most recent change. Returns `false` if there are no changes to
/// undo.
pub fn undo(self: *Edit) !bool {
    if (self.undo_stack.items.len == 0)
        return false;

    self.redo_stack.append(self.gpa, try self.undo_stack.pop().swap(self));
    return true;
}

/// Redoes the most recently undone change. Returns `false` if there are no
/// changes to redo.
pub fn redo(self: *Edit) !bool {
    if (self.redo_stack.items.len == 0)
        return false;

    self.pushUndo(try self.redo_stack.pop().swap(self));
    return true;
}
