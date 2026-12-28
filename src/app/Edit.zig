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

/// A sequence of notes.
pub const Pattern = struct {
    /// Sorted by notes' first tick, in ascending order.
    notes: std.ArrayList(Note) = .empty,

    /// Represents a pattern.
    pub const Id = slot_map.Id;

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

pub const Note = struct {
    first_tick: u16,
    last_tick: u16,
    pitch: u7,
    volume: u4 = 0xf,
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
    for (self.channels.items) |*chan|
        chan.deinit(self.gpa);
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

/// Removes the channel at `index` and returns it.
pub fn removeChannel(self: *Edit, index: u16) Channel {
    return self.channels.orderedRemove(index);
}

/// Inserts `section` into the channel at `channel_index` and returns its new
/// index.
pub fn insertSection(self: *Edit, channel_index: u16, section: Section) !u16 {
    const sections = &self.channels.items[channel_index].sections;
    if (sections.items.len >= std.math.maxInt(u16))
        return error.IndexOverflow;

    const index = self.sectionIndex(channel_index, section.first_tick);
    try sections.insert(self.gpa, index, section);
    return index;
}

/// Removes the section at `section_index` from the channel at `channel_index`
/// and returns it.
pub fn removeSection(self: *Edit, channel_index: u16, section_index: u16) void {
    _ = self.channels.items[channel_index].sections.orderedRemove(section_index);
}

/// Moves the section at `section_index` in the channel at `channel_index` to
/// start at `first_tick`. Returns the new index of the section.
pub fn moveSection(self: *Edit, channel_index: u16, section_index: u16, first_tick: u64) u16 {
    const sections = self.channels.items[channel_index].sections.items;
    const index = self.sectionIndex(channel_index, first_tick);
    std.mem.swap(Section, &sections[section_index], &sections[index]);
    sections[index].first_tick = first_tick;
    return index;
}

/// Adds `pattern` and returns its new ID.
pub fn addPattern(self: *Edit, pattern: Pattern) !Pattern.Id {
    return self.patterns.insert(self.gpa, pattern);
}

/// Removes the pattern associated with `id` and returns it.
pub fn removePattern(self: *Edit, id: Pattern.Id) Pattern {
    return self.patterns.remove(id);
}

/// Inserts `note` into the pattern associated with `pattern_id` and returns its
/// new index.
pub fn insertNote(self: *Edit, pattern_id: Pattern.Id, note: Note) !u16 {
    const notes = &self.patterns.ptr(pattern_id).notes;
    if (notes.items.len >= std.math.maxInt(u16))
        return error.IndexOverflow;

    const index = std.sort.partitionPoint(Note, notes.items, note.first_tick, doesNoteStartBefore);
    try notes.insert(self.gpa, index, note);
    return @intCast(index);
}

/// Removes the note at `note_index` from the pattern associated with
/// `pattern_id`.
pub fn removeNote(self: *Edit, pattern_id: Pattern.Id, note_index: u16) void {
    _ = self.patterns.ptr(pattern_id).notes.orderedRemove(note_index);
}

/// Moves the note at `note_index` in the channel at `channel_index` to start at
/// `first_tick`. Returns the new index of the note.
pub fn moveNote(self: *Edit, pattern_id: Pattern.Id, note_index: u16, first_tick: u16, pitch: u7) u16 {
    const notes = self.patterns.get(pattern_id).notes.items;
    const index = self.noteIndex(pattern_id, first_tick);
    std.mem.swap(Pattern.Note, &notes[note_index], &notes[index]);
    notes[index].first_tick = first_tick;
    notes[index].pitch = pitch;
    return index;
}

fn sectionIndex(self: Edit, channel_index: u16, first_tick: u64) u16 {
    return @intCast(std.sort.partitionPoint(Section, self.channels.items[channel_index].sections.items, first_tick, doesSectionStartBefore));
}

fn noteIndex(self: Edit, pattern_id: Pattern.Id, first_tick: u16) u16 {
    return @intCast(std.sort.partitionPoint(Note, self.patterns.get(pattern_id).notes.items, first_tick, doesNoteStartBefore));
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
