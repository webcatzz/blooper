//! Track data used to synthesize audio.

const std = @import("std");

const Track = @This();

/// The playback rate, in ticks-per-second.
tempo: u16 = 450,
/// The channels in the track.
///
/// There should be no more than 2^16 channels.
channels: []Channel = &.{},
/// The patterns in the track.
///
/// There should be no more than 2^16 patterns.
patterns: []Pattern = &.{},

pub const Channel = struct {
    /// The instrument used to play notes in the channel.
    instrument: Instrument = .{ .base = .{ .chip_pulse = 0.5 } },
    /// The sections in the channel.
    ///
    /// There should be no more than 2^16 sections.
    sections: []Section = &.{},
};

pub const Section = struct {
    first_tick: u64,
    last_tick: u64,
    pat_i: u16,
};

pub const Pattern = struct {
    /// The notes in the channel.
    ///
    /// There should be no more than 2^16 notes.
    notes: []Note = &.{},
};

pub const Note = struct {
    first_tick: u16,
    last_tick: u16,
    pitch: u7,
    volume: u8 = 0xff,
};

pub const Instrument = struct {
    base: Base,

    pub const Base = union(enum) {
        /// A pulse chip with a variable duty cycle.
        chip_pulse: f32,
        /// A triangle chip.
        chip_triangle,
        /// A sine chip.
        chip_sine,
    };
};

// Encoding and decoding

/// Asserts that `writer` has a buffer with a capacity of at least 8 bytes.
pub fn encode(self: Track, writer: std.Io.Writer) !void {
    try writer.writeInt(u16, self.tempo, .little);

    try writer.writeInt(u16, @intCast(self.channels.len), .little);
    for (self.channels) |chan| {
        try writer.writeInt(u16, @intCast(chan.sections.len), .little);
        for (chan.sections) |sect| {
            try writer.writeInt(u64, sect.first_tick, .little);
            try writer.writeInt(u64, sect.last_tick, .little);
            try writer.writeInt(u16, sect.pat_i, .little);
        }
    }

    try writer.writeInt(u16, @intCast(self.patterns.len), .little);
    for (self.patterns) |pat| {
        try writer.writeInt(u16, @intCast(pat.notes.len), .little);
        for (pat.notes) |note| {
            try writer.writeInt(u16, note.first_tick, .little);
            try writer.writeInt(u16, note.last_tick, .little);
            try writer.writeInt(u8, note.pitch, .little);
            try writer.writeInt(u8, note.volume, .little);
        }
    }
}

/// Asserts that `reader` has a buffer with a capacity of at least 8 bytes.
pub fn decode(reader: std.Io.Reader, gpa: std.mem.Allocator) !Track {
    const tempo = try reader.takeInt(u16, .little);

    const chan_count = try reader.takeInt(u16, .little);
    const chans = try gpa.alloc(Channel, chan_count);
    @memset(chans, .{});
    errdefer {
        for (chans) |chan|
            gpa.free(chan.sections);
        gpa.free(chans);
    }

    for (chans) |*chan| {
        const sect_count = try reader.takeInt(u16, .little);
        chan.sections = try gpa.alloc(Section, sect_count);

        for (chan.sections) |*sect|
            sect = .{
                .first_tick = try reader.takeInt(u64, .little),
                .last_tick = try reader.takeInt(u64, .little),
                .pat_i = try reader.takeInt(u16, .little),
            };
    }

    const pat_count = try reader.takeInt(u16, .little);
    const pats = try gpa.alloc(Pattern, pat_count);
    @memset(pats, .{});
    errdefer {
        for (pats) |pat|
            gpa.free(pat.notes);
        gpa.free(pats);
    }

    for (pats) |*pat| {
        const note_count = try reader.takeInt(u16, .little);
        pat.notes = try gpa.alloc(Note, note_count);

        for (pat.notes) |*note|
            note = .{
                .first_tick = try reader.takeInt(u16, .little),
                .last_tick = try reader.takeInt(u16, .little),
                .pitch = try reader.takeInt(u8, .little),
                .volume = try reader.takeInt(u8, .little),
            };
    }

    return .{
        .tempo = tempo,
        .channels = chans,
        .patterns = pats,
    };
}
