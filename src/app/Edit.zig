//! An editable track.

const slot_map = @import("slot_map");
const std = @import("std");
const synth = @import("synth");

const Edit = @This();

tempo: u16 = 450,
channels: std.ArrayList(Channel) = .empty,
patterns: slot_map.SlotMap(Pattern) = .empty,

/// A stack of instructions for undoing recent changes.
undo_stack: std.ArrayList(Change),
/// A stack of instructions for redoing recently undone changes.
redo_stack: std.ArrayList(Change) = .empty,

/// The allocator used by the edit.
gpa: std.mem.Allocator,

pub const Channel = struct {
    type: Type = .melody,
    name: std.ArrayList(u8) = .empty,
    is_muted: bool = false,
    sections: std.ArrayList(Section) = .empty,

    pub const Type = enum {
        melody,
    };

    pub fn deinit(self: *Channel, gpa: std.mem.Allocator) void {
        self.name.deinit(gpa);
        self.sections.deinit(gpa);
    }

    /// Inserts a section, maintaining the sortedness of the list. Returns its
    /// new index, or `error.IndexOverflow` if no more valid indices exist.
    pub fn insertSection(self: *Channel, gpa: std.mem.Allocator, section: Section) !u16 {
        if (self.sections.items.len >= std.math.maxInt(u16))
            return error.IndexOverflow;

        const index = std.sort.partitionPoint(Section, self.sections.items, section.first_tick, struct {
            fn doesSectionStartBefore(tick: u64, other_section: Section) bool {
                return other_section.first_tick < tick;
            }
        }.doesSectionStartBefore);

        try self.sections.insert(gpa, index, section);
        return @intCast(index);
    }

    /// Returns the index of the first section intersecting the given tick.
    pub fn partition(self: Channel, tick: u64) u16 {
        return @intCast(std.sort.partitionPoint(Section, self.sections.items, tick, struct {
            fn doesSectionEndBefore(end_tick: u64, sect: Section) bool {
                return sect.last_tick < end_tick;
            }
        }.doesSectionEndBefore));
    }
};

pub const Section = struct {
    first_tick: u64,
    last_tick: u64,
    data: union {
        pattern_id: Pattern.Id,
    },

    pub fn duration(self: Section) u64 {
        return self.last_tick - self.first_tick;
    }
};

pub const Pattern = struct {
    notes: std.ArrayList(Note) = .empty,

    pub const Id = slot_map.Id;

    pub const Note = struct {
        first_tick: u16,
        last_tick: u16,
        pitch: u7,
        volume: u4 = 0xf,

        pub fn duration(self: Note) u16 {
            return self.last_tick - self.first_tick;
        }
    };

    /// Frees the pattern.
    ///
    /// The pattern should not be used after calling this function.
    pub fn deinit(self: *Pattern, gpa: std.mem.Allocator) void {
        self.notes.deinit(gpa);
    }

    /// Inserts a note, maintaining the sortedness of the list. Returns its new
    /// index, or `error.IndexOverflow` if no more valid indices exist.
    pub fn insertNote(self: *Pattern, gpa: std.mem.Allocator, note: Note) !u16 {
        if (self.notes.items.len >= std.math.maxInt(u16))
            return error.IndexOverflow;

        const index = std.sort.partitionPoint(Note, self.notes.items, note.first_tick, struct {
            fn doesNoteStartBefore(tick: u16, other_note: Note) bool {
                return other_note.first_tick < tick;
            }
        }.doesNoteStartBefore);

        try self.notes.insert(gpa, index, note);
        return @intCast(index);
    }

    /// Returns the index of the first note intersecting the given tick.
    pub fn partition(self: Pattern, tick: u64) u16 {
        return @intCast(std.sort.partitionPoint(Note, self.notes.items, tick, struct {
            fn doesNoteEndBefore(end_tick: u64, note: Note) bool {
                return note.last_tick < end_tick;
            }
        }.doesNoteEndBefore));
    }

    /// Returns a slice containing all notes intersecting the range between
    /// `first_tick` and `last_tick` (inclusive).
    pub fn slice(self: Pattern, first_tick: u16, last_tick: u16) []Note {
        const min_index = self.partition(first_tick);
        for (self.notes.items[min_index..], 0..) |note, i|
            if (note.first_tick > last_tick)
                return self.notes.items[min_index..i];
        return self.notes.items[min_index..];
    }
};

/// A discrete change.
pub const Change = union(enum) {
    insert_channel: struct { index: u16, channel: Channel },
    remove_channel: struct { index: u16 },

    insert_section: struct { channel_index: u16, section: Section },
    remove_section: struct { channel_index: u16, section_index: u16 },

    insert_note: struct { pattern_id: Pattern.Id, note: Pattern.Note },
    remove_note: struct { pattern_id: Pattern.Id, note_index: u16 },

    fn deinit(self: *Change, gpa: std.mem.Allocator) void {
        switch (self.*) {
            .insert_channel => self.insert_channel.channel.deinit(gpa),
            else => {},
        }
    }

    fn swap(self: *Change, edit: *Edit) !Change {
        _ = self;
        _ = edit;
        @panic("TODO");
    }

    /// Inserts an empty channel at `chan_i`.
    fn insertChannel(edit: *Edit, chan_i: u16, chan: Channel) !void {
        if (edit.channels.items.len >= std.math.maxInt(u16))
            return error.IndexOverflow;

        try edit.channels.insert(edit.gpa, chan_i, chan);
    }

    /// Removes the channel at `chan_i`.
    fn removeChannel(edit: *Edit, chan_i: u16) Channel {
        return edit.channels.orderedRemove(chan_i);
    }

    /// Inserts `sect` into the channel at `chan_i`. Returns its new index.
    fn insertSection(edit: *Edit, chan_i: u16, sect: Section) !u16 {
        return edit.channels.items[chan_i].insertSection(edit.gpa, sect);
    }

    /// Removes the section at `sect_i` from the channel at `chan_i`.
    fn removeSection(edit: *Edit, chan_i: u16, sect_i: u16) Section {
        return edit.channels.items[chan_i].sections.orderedRemove(sect_i);
    }

    /// Creates a new pattern and returns its ID.
    fn addPattern(edit: *Edit) !Pattern.Id {
        return edit.patterns.insert(edit.gpa, .{});
    }

    /// Removes the pattern with `id`.
    fn removePattern(edit: *Edit, id: Pattern.Id) void {
        edit.patterns.remove(id);
    }

    /// Inserts `note` into the pattern with `pattern_id`.
    fn insertNote(edit: *Edit, pattern_id: Pattern.Id, note: Pattern.Note) !u16 {
        return edit.patterns.ptr(pattern_id).insertNote(edit.gpa, note);
    }

    /// Removes the note at `note_index` from the pattern with `pattern_id`.
    fn removeNote(edit: *Edit, pattern_id: Pattern.Id, note_index: u16) Pattern.Note {
        return edit.patterns.ptr(pattern_id).notes.orderedRemove(note_index);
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
    for (self.channels.items) |*chan|
        chan.deinit(self.gpa);
    self.channels.deinit(self.gpa);

    var pattern_iterator = self.patterns.ptrIterator();
    while (pattern_iterator.next()) |pattern|
        pattern.deinit(self.gpa);
    self.patterns.deinit(self.gpa);

    for (self.undo_stack.items) |*change|
        change.deinit(self.gpa);
    self.undo_stack.deinit(self.gpa);

    for (self.redo_stack.items) |*change|
        change.deinit(self.gpa);
    self.redo_stack.deinit(self.gpa);

    self.* = undefined;
}

/// Inserts an empty channel at `index`.
pub fn insertChannel(self: *Edit, index: u16) !void {
    try Change.insertChannel(self, index, .{});
    self.pushUndo(.{ .remove_channel = .{ .index = index } });
}

/// Removes the channel at `index`.
pub fn removeChannel(self: *Edit, index: u16) void {
    const channel = Change.removeChannel(self, index);
    self.pushUndo(.{ .insert_channel = .{ .index = index, .channel = channel } });
}

/// Inserts `sect` into the channel at `channel_index`. Returns its new index.
///
/// Note that the index is not stable and may change if the channel is modified.
pub fn insertSection(self: *Edit, channel_index: u16, section: Section) !u16 {
    const section_index = try Change.insertSection(self, channel_index, section);
    self.pushUndo(.{ .remove_section = .{ .channel_index = channel_index, .section_index = section_index } });
    return section_index;
}

/// Removes the section at `section_index` from the channel at `channel_index`.
pub fn removeSection(self: *Edit, channel_index: u16, section_index: u16) void {
    const section = Change.removeSection(self, channel_index, section_index);
    self.pushUndo(.{ .insert_section = .{ .channel_index = channel_index, .section = section } });
}

pub fn addPattern(self: *Edit) !Pattern.Id {
    return Change.addPattern(self);
}

pub fn removePattern(self: *Edit, id: Pattern.Id) void {
    return Change.removePattern(self, id);
}

/// Inserts `note` into the pattern with `pattern_id`.
pub fn insertNote(self: *Edit, pattern_id: Pattern.Id, note: Pattern.Note) !u16 {
    const note_index = try Change.insertNote(self, pattern_id, note);
    self.pushUndo(.{ .remove_note = .{ .pattern_id = pattern_id, .note_index = note_index } });
    return note_index;
}

/// Removes the note at `note_index` from the pattern with `pattern_id`.
pub fn removeNote(self: *Edit, pattern_id: Pattern.Id, note_index: u16) void {
    const note = Change.removeNote(self, pattern_id, note_index);
    self.pushUndo(.{ .insert_note = .{ .pattern_id = pattern_id, .note = note } });
}

/// Pushes `change` onto the undo stack.
fn pushUndo(self: *Edit, change: Change) void {
    if (self.undo_stack.items.len == self.undo_stack.capacity) {
        var old_change = self.undo_stack.orderedRemove(0);
        old_change.deinit(self.gpa);
    }

    self.undo_stack.appendAssumeCapacity(change);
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

/// Compiles the track into a playable format for the synth.
pub fn compile(self: Edit, gpa: std.mem.Allocator) !synth.data.Sequence {
    var sequence: synth.data.Sequence = .empty;
    errdefer sequence.deinit(gpa);

    for (self.channels.items) |channel|
        switch (channel.type) {
            .melody => for (channel.sections.items) |section| {
                const pattern = self.patterns.get(section.data.pattern_id);

                var min_index: usize = 0;
                for (pattern.notes.items) |note| {
                    const first_tick = note.first_tick + section.first_tick;
                    const note_start_index = std.sort.partitionPoint(synth.data.Event, sequence.events.items[min_index..], first_tick, isEventBefore);
                    try sequence.events.insert(gpa, note_start_index, .{ .tick = first_tick, .instruction = .{ .start_note = note.pitch } });

                    const last_tick = note.last_tick + section.first_tick;
                    const note_end_index = std.sort.partitionPoint(synth.data.Event, sequence.events.items[min_index..], last_tick, isEventBefore);
                    try sequence.events.insert(gpa, note_end_index, .{ .tick = last_tick, .instruction = .{ .end_note = note.pitch } });

                    min_index = note_start_index;
                }
            },
        };

    return sequence;
}

fn isEventBefore(tick: u64, event: synth.data.Event) bool {
    return event.tick < tick;
}
