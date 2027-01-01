//! An editable track.

const slot_map = @import("slot_map");
const std = @import("std");
const Synth = @import("Synth");

const Edit = @This();

/// The speed at which the track should be played, in ticks-per-second.
tempo: u16 = 150,
/// The channels in the track.
channels: std.ArrayList(Channel) = .empty,
/// The patterns in the track.
patterns: slot_map.SlotMap(Pattern) = .empty,

gpa: std.mem.Allocator,

/// A configurable sequence of sections.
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

    /// Returns a slice containing all sections that start before or on `tick`.
    pub fn sliceMaxFirstTick(self: Channel, tick: u64) []Section {
        return self.sections.items[0..sectionPartitionPoint(self.sections.items, tick)];
    }
};

/// An interval containing additional data depending on the type of its channel.
pub const Section = struct {
    first_tick: u64,
    last_tick: u64,
    data: Data,

    /// Coordinates uniquely identifying a section.
    pub const Coords = struct {
        channel_index: u16,
        section_index: u16,
    };

    /// Additional data carried by a section, depending on the type of its
    /// channel.
    pub const Data = union {
        melody: struct { pattern_id: Pattern.Id },
    };

    /// Returns the duration of the section, in ticks.
    pub fn duration(section: *const Section) u64 {
        return section.last_tick - section.first_tick;
    }
};

/// A sequence of notes.
pub const Pattern = struct {
    /// Sorted by notes' first tick, in ascending order.
    notes: std.ArrayList(Note),
    /// The number of sections referencing this pattern.
    ///
    /// If `0`, the pattern may be safely deinitialized.
    ref_count: u16,

    /// Represents a pattern.
    pub const Id = slot_map.Id;

    /// Frees the pattern.
    ///
    /// The pattern should not be used after calling this function.
    pub fn deinit(self: *Pattern, gpa: std.mem.Allocator) void {
        self.notes.deinit(gpa);
    }

    /// Returns a slice containing all notes that start before or on `tick`.
    pub fn sliceMaxFirstTick(self: Pattern, tick: u16) []Note {
        return self.notes.items[0..notePartitionPoint(self.notes.items, tick)];
    }
};

/// An interval with a pitch and volume.
pub const Note = struct {
    first_tick: u16,
    last_tick: u16,
    pitch: u7,
    volume: u4 = 0xf,

    /// Returns the duration of the note, in ticks.
    pub fn duration(note: Note) u16 {
        return note.last_tick - note.first_tick;
    }
};

/// Returns a new edit.
///
/// The edit is owned by the caller and should be freed by calling `deinit`.
pub fn init(gpa: std.mem.Allocator) !Edit {
    return .{
        .gpa = gpa,
    };
}

/// Frees the edit.
///
/// The edit should not be used after calling this function.
pub fn deinit(self: *Edit) void {
    for (self.channels.items) |*channel|
        channel.deinit(self.gpa);
    self.channels.deinit(self.gpa);

    var pattern_iterator = self.patterns.ptrIterator();
    while (pattern_iterator.next()) |pattern|
        pattern.deinit(self.gpa);
    self.patterns.deinit(self.gpa);
}

// Track editing

/// Inserts `channel` at `index`.
pub fn insertChannel(self: *Edit, index: u16, channel: Channel) !void {
    if (self.channels.items.len >= std.math.maxInt(u16))
        return error.IndexOverflow;
    try self.channels.insert(self.gpa, index, channel);
}

/// Removes the channel at `index`.
pub fn removeChannel(self: *Edit, index: u16) void {
    _ = self.channels.orderedRemove(index);
}

/// Inserts a new section in the interval from `first_tick` to `last_tick` in
/// the channel at `channel_index` and returns its index.
pub fn insertSection(self: *Edit, channel_index: u16, first_tick: u64, last_tick: u64) !u16 {
    const channel = &self.channels.items[channel_index];
    if (channel.sections.items.len >= std.math.maxInt(u16))
        return error.IndexOverflow;

    const data: Section.Data = switch (channel.type) {
        .melody => .{
            .melody = .{
                .pattern_id = try self.patterns.insert(self.gpa, .{ .notes = .empty, .ref_count = 1 }),
            },
        },
    };

    const index = sectionPartitionPoint(channel.sections.items, first_tick);
    try channel.sections.insert(self.gpa, index, .{ .first_tick = first_tick, .last_tick = last_tick, .data = data });
    return index;
}

/// Removes the section at `section_index` from the channel at `channel_index`.
pub fn removeSection(self: *Edit, channel_index: u16, section_index: u16) void {
    const channel = &self.channels.items[channel_index];
    const section = channel.sections.orderedRemove(section_index);

    switch (channel.type) {
        .melody => {
            const pattern = self.patterns.ptr(section.data.melody.pattern_id);
            if (pattern.ref_count == 1)
                _ = self.patterns.remove(section.data.melody.pattern_id)
            else
                pattern.ref_count -= 1;
        },
    }
}

/// Moves the section at `section_index` in the channel at `channel_index` to
/// start at `first_tick`. Returns the new index of the section.
pub fn moveSection(self: *Edit, channel_index: u16, section_index: u16, first_tick: u64) u16 {
    const sections = self.channels.items[channel_index].sections.items;
    const new_index = reorderSection(sections, section_index, first_tick);
    sections[new_index].last_tick = first_tick + sections[new_index].duration();
    sections[new_index].first_tick = first_tick;
    return new_index;
}

/// Moves the start of the section at `section_index` in the channel at
/// `channel_index` to `first_tick`. Returns the new index of the section.
///
/// Asserts `first_tick` is before or equal to the section's last tick.
pub fn resizeSectionStart(self: *Edit, channel_index: u16, section_index: u16, first_tick: u64) u16 {
    const sections = self.channels.items[channel_index].sections.items;
    std.debug.assert(first_tick <= sections[section_index].last_tick);
    const new_index = reorderSection(sections, section_index, first_tick);
    sections[new_index].first_tick = first_tick;
    return new_index;
}

/// Moves the end of the section at `section_index` in the channel at
/// `channel_index` to `last_tick`.
///
/// Asserts `last_tick` is after or equal to the section's first tick.
pub fn resizeSectionEnd(self: *Edit, channel_index: u16, section_index: u16, last_tick: u64) void {
    const section = &self.channels.items[channel_index].sections.items[section_index];
    std.debug.assert(section.first_tick <= last_tick);
    section.last_tick = last_tick;
}

/// Inserts `note` into the pattern associated with `pattern_id` and returns its
/// new index.
pub fn insertNote(self: *Edit, pattern_id: Pattern.Id, note: Note) !u16 {
    const notes = &self.patterns.ptr(pattern_id).notes;
    if (notes.items.len >= std.math.maxInt(u16))
        return error.IndexOverflow;

    const index = notePartitionPoint(notes.items, note.first_tick);
    try notes.insert(self.gpa, index, note);
    return index;
}

/// Removes the note at `note_index` from the pattern associated with
/// `pattern_id`.
pub fn removeNote(self: *Edit, pattern_id: Pattern.Id, note_index: u16) void {
    _ = self.patterns.ptr(pattern_id).notes.orderedRemove(note_index);
}

/// Moves the note at `note_index` in the channel at `channel_index` to start at
/// `first_tick` with `pitch`. Returns the new index of the note.
pub fn moveNote(self: *Edit, pattern_id: Pattern.Id, note_index: u16, first_tick: u16, pitch: u7) u16 {
    const notes = self.patterns.constPtr(pattern_id).notes.items;
    const new_index = reorderNote(notes, note_index, first_tick);
    notes[new_index].last_tick = first_tick + notes[new_index].duration();
    notes[new_index].first_tick = first_tick;
    notes[new_index].pitch = pitch;
    return new_index;
}

/// Moves the start of the note at `note_index` in the pattern associated with
/// `pattern_id` to `first_tick`. Returns the new index of the note.
///
/// Asserts `first_tick` is before or equal to the section's last tick.
pub fn resizeNoteStart(self: *Edit, pattern_id: Pattern.Id, note_index: u16, first_tick: u16) u16 {
    const notes = self.patterns.constPtr(pattern_id).notes.items;
    std.debug.assert(first_tick <= notes[note_index].last_tick);
    const new_index = reorderNote(notes, note_index, first_tick);
    notes[new_index].first_tick = first_tick;
    return new_index;
}

/// Moves the end of the note at `note_index` in the pattern associated with
/// `pattern_id` to `last_tick`.
///
/// Asserts `last_tick` is after or equal to the section's first tick.
pub fn resizeNoteEnd(self: *Edit, pattern_id: Pattern.Id, note_index: u16, last_tick: u16) void {
    const note = &self.patterns.constPtr(pattern_id).notes.items[note_index];
    std.debug.assert(note.first_tick <= last_tick);
    note.last_tick = last_tick;
}

// Compilation

/// Compiles the track into a playable format for the synth.
pub fn compile(self: Edit, gpa: std.mem.Allocator) !Synth.Track {
    var sequence: Synth.Track.Sequence = .empty;
    errdefer sequence.deinit(gpa);

    for (self.channels.items) |channel|
        switch (channel.type) {
            .melody => for (channel.sections.items) |section| {
                const pattern = self.patterns.get(section.data.melody.pattern_id);

                for (pattern.notes.items) |note| {
                    if (note.first_tick + section.first_tick > section.last_tick)
                        break;

                    const first_tick = note.first_tick + section.first_tick;
                    const note_start_index = std.sort.partitionPoint(Synth.Track.Event, sequence.events.items, first_tick, isEventBefore);
                    try sequence.events.insert(gpa, note_start_index, .{ .tick = first_tick, .instruction = .{ .start_note = note.pitch } });

                    const last_tick = @min(note.last_tick + section.first_tick, section.last_tick);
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

fn doesNoteStartBefore(tick: u16, note: Note) bool {
    return note.first_tick < tick;
}

fn doesSectionStartBefore(tick: u64, section: Section) bool {
    return section.first_tick < tick;
}

fn isEventBefore(tick: u64, event: Synth.Track.Event) bool {
    return event.tick < tick;
}

/// Returns the index of the partition point of `notes`, dividing notes starting
/// before and after `tick`.
fn notePartitionPoint(notes: []const Note, first_tick: u16) u16 {
    return @intCast(std.sort.partitionPoint(Note, notes, first_tick, doesNoteStartBefore));
}

/// Returns the index of the partition point of `sections`, dividing sections
/// starting before and after `tick`.
fn sectionPartitionPoint(sections: []const Section, first_tick: u64) u16 {
    return @intCast(std.sort.partitionPoint(Section, sections, first_tick, doesSectionStartBefore));
}

/// Returns `true` if `notes` are sorted by their first tick.
fn areNotesSorted(notes: []const Note) bool {
    return std.sort.isSorted(Note, notes, {}, struct {
        fn lessThan(_: void, note_a: Note, note_b: Note) bool {
            return note_a.first_tick < note_b.first_tick;
        }
    }.lessThan);
}

/// Returns `true` if `sections` are sorted by their first tick.
fn areSectionsSorted(sections: []const Section) bool {
    return std.sort.isSorted(Section, sections, {}, struct {
        fn lessThan(_: void, section_a: Section, section_b: Section) bool {
            return section_a.first_tick < section_b.first_tick;
        }
    }.lessThan);
}

/// Reorders the note at `index` in `notes` such that `notes` would remain
/// sorted if the note started with `first_tick`, and returns its new index.
///
/// Note that the note itself is not modified, and that `notes` may become
/// unsorted as a result of calling this function.
fn reorderNote(notes: []Note, index: u16, first_tick: u16) u16 {
    switch (std.math.order(first_tick, notes[index].first_tick)) {
        .lt => {
            const new_index = notePartitionPoint(notes[0..index], first_tick);
            rotateOneRight(Note, notes[new_index .. index + 1]);
            return new_index;
        },

        .gt => {
            const new_index = index + notePartitionPoint(notes[index + 1 ..], first_tick);
            rotateOneLeft(Note, notes[index .. new_index + 1]);
            return new_index;
        },

        .eq => return index,
    }
}

/// Reorders the section at `index` in `sections` such that `sections` would
/// remain sorted if the section started with `first_tick`, and returns its new
/// index.
///
/// Note that the section itself is not modified, and that `sections` may become
/// unsorted as a result of calling this function.
fn reorderSection(sections: []Section, index: u16, first_tick: u64) u16 {
    switch (std.math.order(first_tick, sections[index].first_tick)) {
        .lt => {
            const new_index = sectionPartitionPoint(sections[0..index], first_tick);
            rotateOneRight(Section, sections[new_index .. index + 1]);
            return new_index;
        },

        .gt => {
            const new_index = index + sectionPartitionPoint(sections[index + 1 ..], first_tick);
            rotateOneLeft(Section, sections[index .. new_index + 1]);
            return new_index;
        },

        .eq => return index,
    }
}

/// Moves all items in `buf` one to the left, wrapping the first element around.
fn rotateOneLeft(T: type, buf: []T) void {
    if (buf.len == 0) return;
    const item = buf[0];
    @memmove(buf[0 .. buf.len - 1], buf[1..]);
    buf[buf.len - 1] = item;
}

/// Moves all items in `buf` one to the right, wrapping the last element around.
fn rotateOneRight(T: type, buf: []T) void {
    if (buf.len == 0) return;
    const item = buf[buf.len - 1];
    @memmove(buf[1..], buf[0 .. buf.len - 1]);
    buf[0] = item;
}

// Tests

test insertSection {
    var edit: Edit = try .init(std.testing.allocator);
    defer edit.deinit();

    try edit.insertChannel(0, .{});

    // Base
    _ = try edit.insertSection(0, 0, 0);
    try std.testing.expectEqual(1, edit.channels.items[0].sections.items.len);

    // Ordered
    _ = try edit.insertSection(0, 6, 6);
    try std.testing.expectEqual(2, edit.channels.items[0].sections.items.len);
    try std.testing.expect(areSectionsSorted(edit.channels.items[0].sections.items));

    // Unordered
    _ = try edit.insertSection(0, 2, 2);
    try std.testing.expectEqual(3, edit.channels.items[0].sections.items.len);
    try std.testing.expect(areSectionsSorted(edit.channels.items[0].sections.items));

    // Duplicate first tick
    _ = try edit.insertSection(0, 2, 2);
    try std.testing.expectEqual(4, edit.channels.items[0].sections.items.len);
    try std.testing.expect(areSectionsSorted(edit.channels.items[0].sections.items));
}

test moveSection {
    var edit: Edit = try .init(std.testing.allocator);
    defer edit.deinit();

    try edit.insertChannel(0, .{});

    _ = try edit.insertSection(0, 0, 0);
    _ = try edit.insertSection(0, 2, 2);
    _ = try edit.insertSection(0, 4, 4);
    _ = try edit.insertSection(0, 6, 6);
    _ = try edit.insertSection(0, 8, 8);
    try std.testing.expect(areSectionsSorted(edit.channels.items[0].sections.items));

    // move right
    _ = edit.moveSection(0, 1, 5);
    try std.testing.expect(areSectionsSorted(edit.channels.items[0].sections.items));

    // move left
    _ = edit.moveSection(0, 3, 1);
    try std.testing.expect(areSectionsSorted(edit.channels.items[0].sections.items));
}

test "pattern allocation and deallocation" {
    var edit: Edit = try .init(std.testing.allocator);
    defer edit.deinit();

    try edit.insertChannel(0, .{ .type = .melody });

    _ = try edit.insertSection(0, undefined, undefined);
    try std.testing.expectEqual(1, edit.patterns.count());

    edit.removeSection(0, 0);
    try std.testing.expectEqual(0, edit.patterns.count());
}

test areSectionsSorted {
    try std.testing.expect(areSectionsSorted(&.{}));

    try std.testing.expect(areSectionsSorted(&.{
        .{ .first_tick = 0, .last_tick = undefined, .data = undefined },
    }));

    try std.testing.expect(areSectionsSorted(&.{
        .{ .first_tick = 1, .last_tick = undefined, .data = undefined },
        .{ .first_tick = 2, .last_tick = undefined, .data = undefined },
    }));

    try std.testing.expect(!areSectionsSorted(&.{
        .{ .first_tick = 2, .last_tick = undefined, .data = undefined },
        .{ .first_tick = 1, .last_tick = undefined, .data = undefined },
    }));
}
