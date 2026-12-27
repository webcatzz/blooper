//! An editable track.

const slot_map = @import("slot_map");
const std = @import("std");
const Synth = @import("Synth");

const Edit = @This();

/// The speed at which the track is played, in ticks-per-second.
tempo: u16 = 150,
/// The channels in the track.
channels: std.ArrayList(Channel) = .empty,
/// The patterns in the track.
patterns: slot_map.SlotMap(Pattern) = .empty,

/// A stack of instructions for undoing recent changes.
undo_stack: std.ArrayList(Change),
/// A stack of instructions for redoing recently undone changes.
redo_stack: std.ArrayList(Change) = .empty,

/// The allocator used by the edit.
gpa: std.mem.Allocator,

/// An audio source. Contains a set of sections.
pub const Channel = struct {
    /// Determines the additional data stored by sections.
    type: Type = .melody,
    name: std.ArrayList(u8) = .empty,
    /// If `true`, the channel should not generate audio.
    is_muted: bool = false,
    /// Sorted by sections' first tick, in ascending order.
    sections: std.ArrayList(Section) = .empty,

    pub const Type = enum {
        melody,
    };

    /// Frees the channel.
    ///
    /// The channel should not be used after calling this function.
    pub fn deinit(self: *Channel, gpa: std.mem.Allocator) void {
        self.name.deinit(gpa);
        self.sections.deinit(gpa);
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
};

pub const Pattern = struct {
    /// Sorted by notes' first tick, in ascending order.
    notes: std.ArrayList(Note) = .empty,

    /// Represents a pattern.
    pub const Id = slot_map.Id;

    pub const Note = struct {
        first_tick: u16,
        last_tick: u16,
        pitch: u7,
        volume: u4 = 0xf,
    };

    /// Frees the pattern.
    ///
    /// The pattern should not be used after calling this function.
    pub fn deinit(self: *Pattern, gpa: std.mem.Allocator) void {
        self.notes.deinit(gpa);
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
const Change = union(enum) {
    insert_channel: struct { index: u16, channel: Channel },
    remove_channel: struct { index: u16 },

    insert_section: struct { channel_index: u16, section: Section },
    remove_section: struct { channel_index: u16, section_index: u16 },
    move_section: struct { channel_index: u16, section_index: u16, first_tick: u16 },

    insert_pattern: struct { pattern: Pattern },
    remove_pattern: struct { id: Pattern.Id },

    insert_note: struct { pattern_id: Pattern.Id, note: Pattern.Note },
    remove_note: struct { pattern_id: Pattern.Id, note_index: u16 },
    move_note: struct { pattern_id: Pattern.Id, note_index: u16, first_tick: u16, pitch: u7 },

    multiple: std.ArrayList(Change),

    /// Frees the change.
    ///
    /// The change should not be used after calling this function.
    fn deinit(self: *Change, gpa: std.mem.Allocator) void {
        switch (self.*) {
            .insert_channel => |*args| args.channel.deinit(gpa),
            .multiple => |*list| list.deinit(gpa),
            else => {},
        }
    }

    /// Applies the change to `edit`.
    fn apply(self: *Change, edit: *Edit) !Change {
        _ = self;
        _ = edit;
    }

    /// Applies the change to `edit` and returns a new change that will negate
    /// the effects of the change when applied.
    fn swap(self: *Change, edit: *Edit) !Change {
        _ = self;
        _ = edit;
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

/// Inserts `channel` at `index`.
fn insertChannelIrreversible(self: *Edit, index: u16, channel: Channel) !void {
    if (self.channels.items.len >= std.math.maxInt(u16))
        return error.IndexOverflow;

    try self.channels.insert(self.gpa, index, channel);
}

/// Inserts `channel` at `index`.
///
/// The effects of this function may be reversed by calling `undo`.
pub fn insertChannel(self: *Edit, index: u16, channel: Channel) !void {
    try self.insertChannelIrreversible(index, channel);
    self.pushUndo(.{ .remove_channel = .{ .index = index } });
}

/// Removes the channel at `index` and returns it.
fn removeChannelIrreversible(self: *Edit, index: u16) Channel {
    return self.channels.orderedRemove(index);
}

/// Removes the channel at `index`.
///
/// The effects of this function may be reversed by calling `undo`.
pub fn removeChannel(self: *Edit, index: u16) void {
    const channel = self.removeChannelIrreversible(index);
    self.pushUndo(.{ .insert_channel = .{ .index = index, .channel = channel } });
}

/// Inserts `section` into the channel at `channel_index` and returns its new
/// index.
fn insertSectionIrreversible(self: *Edit, channel_index: u16, section: Section) !u16 {
    const sections = &self.channels.items[channel_index].sections;
    if (sections.items.len >= std.math.maxInt(u16))
        return error.IndexOverflow;

    const index = std.sort.partitionPoint(Section, sections.items, section.first_tick, doesSectionStartBefore);
    try sections.insert(self.gpa, index, section);
    return @intCast(index);
}

/// Inserts `section` into the channel at `channel_index` and returns its new
/// index.
///
/// The effects of this function may be reversed by calling `undo`.
pub fn insertSection(self: *Edit, channel_index: u16, section: Section) !u16 {
    const section_index = try self.insertSectionIrreversible(channel_index, section);
    self.pushUndo(.{ .remove_section = .{ .channel_index = channel_index, .section_index = section_index } });
    return section_index;
}

/// Removes the section at `section_index` from the channel at `channel_index`
/// and returns it.
fn removeSectionIrreversible(self: *Edit, channel_index: u16, section_index: u16) Section {
    return self.channels.items[channel_index].sections.orderedRemove(section_index);
}

/// Removes the section at `section_index` from the channel at `channel_index`.
///
/// The effects of this function may be reversed by calling `undo`.
pub fn removeSection(self: *Edit, channel_index: u16, section_index: u16) void {
    const section = self.removeSectionIrreversible(channel_index, section_index);
    self.pushUndo(.{ .insert_section = .{ .channel_index = channel_index, .section = section } });
}

/// Moves the section at `section_index` in the channel at `channel_index` to
/// start at `first_tick`. Returns the new index of the section.
fn moveSectionIrreversible(self: *Edit, channel_index: u16, section_index: u16, first_tick: u64) !u16 {
    const sections = &self.channels.items[channel_index].sections.items;
    const new_section_index = std.sort.partitionPoint(Pattern.Note, sections, first_tick, doesNoteStartBefore);
    std.mem.swap(Pattern.Note, &sections[section_index], &sections[new_section_index]);
    return new_section_index;
}

/// Moves the section at `section_index` in the channel at `channel_index` to
/// start at `first_tick`. Returns the new index of the section.
///
/// The effects of this function may be reversed by calling `undo`.
pub fn moveSection(self: *Edit, channel_index: u16, section_index: u16, first_tick: u64) !u16 {
    const new_section_index = self.moveSectionIrreversible(channel_index, section_index, first_tick);
    self.pushUndo(.{ .move_section = .{ .channel_index = channel_index, .section_index = section_index, .first_tick = first_tick } });
    return new_section_index;
}

/// Adds `pattern` and returns its new ID.
fn addPatternIrreversible(self: *Edit, pattern: Pattern) !Pattern.Id {
    return self.patterns.insert(self.gpa, pattern);
}

/// Adds `pattern` and returns its new ID.
///
/// The effects of this function may be reversed by calling `undo`.
pub fn addPattern(self: *Edit, pattern: Pattern) !Pattern.Id {
    return self.addPatternIrreversible(pattern);
}

/// Removes the pattern associated with `id` and returns it.
fn removePatternIrreversible(self: *Edit, id: Pattern.Id) Pattern {
    return self.patterns.remove(id);
}

/// Removes the pattern associated with `id`.
///
/// The effects of this function may be reversed by calling `undo`.
pub fn removePattern(self: *Edit, id: Pattern.Id) !void {
    const pattern = self.removePatternIrreversible(id);
    self.pushUndo(.{ .insert_pattern = .{ .pattern = pattern } });
}

/// Inserts `note` into the pattern associated with `pattern_id` and returns its
/// new index.
fn insertNoteIrreversible(self: *Edit, pattern_id: Pattern.Id, note: Pattern.Note) !u16 {
    const notes = &self.patterns.ptr(pattern_id).notes;
    if (notes.items.len >= std.math.maxInt(u16))
        return error.IndexOverflow;

    const index = std.sort.partitionPoint(Pattern.Note, notes.items, note.first_tick, doesNoteStartBefore);

    try notes.insert(self.gpa, index, note);
    return @intCast(index);
}

/// Inserts `note` into the pattern associated with `pattern_id` and returns its
/// new index.
///
/// The effects of this function may be reversed by calling `undo`.
pub fn insertNote(self: *Edit, pattern_id: Pattern.Id, note: Pattern.Note) !u16 {
    const note_index = try self.insertNoteIrreversible(pattern_id, note);
    self.pushUndo(.{ .remove_note = .{ .pattern_id = pattern_id, .note_index = note_index } });
    return note_index;
}

/// Removes the note at `note_index` from the pattern associated with
/// `pattern_id`.
fn removeNoteIrreversible(self: *Edit, pattern_id: Pattern.Id, note_index: u16) Pattern.Note {
    return self.patterns.ptr(pattern_id).notes.orderedRemove(note_index);
}

/// Removes the note at `note_index` from the pattern associated with
/// `pattern_id`.
///
/// The effects of this function may be reversed by calling `undo`.
pub fn removeNote(self: *Edit, pattern_id: Pattern.Id, note_index: u16) void {
    const note = self.removeNoteIrreversible(pattern_id, note_index);
    self.pushUndo(.{ .insert_note = .{ .pattern_id = pattern_id, .note = note } });
}

/// Moves the note at `note_index` in the channel at `channel_index` to start at
/// `first_tick`. Returns the new index of the note.
fn moveNoteIrreversible(self: *Edit, pattern_id: Pattern.Id, note_index: u16, first_tick: u16, pitch: u7) u16 {
    const notes = self.patterns.ptr(pattern_id).notes.items;
    const new_note_index = std.sort.partitionPoint(Pattern.Note, notes, first_tick, doesNoteStartBefore);
    notes.items[note_index].first_tick = pitch;
    notes.items[note_index].pitch = pitch;
    std.mem.swap(Pattern.Note, &notes[note_index], &notes[new_note_index]);
    return new_note_index;
}

/// Moves the note at `note_index` in the channel at `channel_index` to start at
/// `first_tick`. Returns the new index of the note.
///
/// The effects of this function may be reversed by calling `undo`.
pub fn moveNote(self: *Edit, pattern_id: Pattern.Id, note_index: u16, first_tick: u16, pitch: u7) u16 {
    const original_note = self.patterns.get(pattern_id).notes.items[note_index];
    const new_note_index = self.moveNoteIrreversible(pattern_id, note_index, first_tick, pitch);
    self.pushUndo(.{ .move_note = .{ .pattern_id = pattern_id, .note_index = note_index, .first_tick = original_note.first_tick, .pitch = original_note.pitch } });
    return new_note_index;
}

// Undo/redo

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

// Compilation

/// Compiles the track into a playable format for the synth.
pub fn compile(self: Edit, gpa: std.mem.Allocator) !Synth.Track {
    var sequence: Synth.Track.Sequence = .empty;
    errdefer sequence.deinit(gpa);

    for (self.channels.items) |channel|
        switch (channel.type) {
            .melody => for (channel.sections.items) |section| {
                const pattern = self.patterns.get(section.data.pattern_id);

                for (pattern.notes.items) |note| {
                    const first_tick = note.first_tick + section.first_tick;
                    const note_start_index = std.sort.partitionPoint(Synth.Track.Event, sequence.events.items, first_tick, isEventBefore);
                    try sequence.events.insert(gpa, note_start_index, .{ .tick = first_tick, .instruction = .{ .start_note = note.pitch } });

                    const last_tick = note.last_tick + section.first_tick;
                    const note_end_index = std.sort.partitionPoint(Synth.Track.Event, sequence.events.items, last_tick, isEventBefore);
                    try sequence.events.insert(gpa, note_end_index, .{ .tick = last_tick, .instruction = .{ .end_note = note.pitch } });
                }
            },
        };

    return .{
        .tempo = self.tempo,
        .sequence = sequence,
    };
}

// Helpers

fn doesNoteStartBefore(tick: u16, note: Pattern.Note) bool {
    return note.first_tick < tick;
}

fn doesSectionStartBefore(tick: u64, section: Section) bool {
    return section.first_tick < tick;
}

fn isEventBefore(tick: u64, event: Synth.Track.Event) bool {
    return event.tick < tick;
}
