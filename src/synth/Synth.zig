//! Synthesizes audio.

const chip = @import("chip.zig");
const data = @import("data.zig");
const pitch_util = @import("pitch.zig");
const std = @import("std");
const sync = @import("sync");

const Synth = @This();

sequence: data.Sequence = .empty,
/// The synth's current index into `sequence`.
index: usize = 0,
/// The number of ticks left until the next instruction is run.
ticks_left_in_delay: u32 = 0,
/// The number of frames left in the current tick.
frames_left_in_tick: u32 = 0,
/// The number of sequential frames synthesized since the last seek operation.
frames_synthesized: u32 = 0,
/// If `true`, the synth should not synthesize audio.
is_paused: bool = true,

pitches: std.AutoHashMap(u7, void),

/// The speed at which audio is synthesized, in ticks-per-second.
const tempo = 450;

/// An audio buffer.
pub const AudioBuffer = struct {
    /// A pointer to `frame_count` frames, each with `channel_count` channels.
    ptr: [*]f32,
    /// The number of frames in the buffer.
    frame_count: u32,
    /// The number of channels per frame.
    channel_count: u32,

    /// Returns the number of samples in the buffer.
    pub fn sampleCount(self: AudioBuffer) usize {
        return self.frame_count * self.channel_count;
    }

    /// Returns a slice of the buffer starting with the `offset`th frame and
    /// containing `count` frames.
    ///
    /// Asserts that `offset` and `count` are within bounds.
    pub fn slice(self: AudioBuffer, offset: u32, count: u32) AudioBuffer {
        std.debug.assert(offset + count <= self.frame_count);
        return .{
            .ptr = self.ptr + offset * self.channel_count,
            .frame_count = count,
            .channel_count = self.channel_count,
        };
    }

    /// Adds `amount` to the sample in `channel` in `frame`.
    ///
    /// Asserts that `frame` and `channel` are within bounds.
    pub fn add(self: AudioBuffer, frame: u32, channel: u32, amount: f32) void {
        std.debug.assert(frame < self.frame_count);
        std.debug.assert(channel < self.channel_count);
        self.ptr[frame * self.channel_count + channel] += amount;
    }
};

/// Returns a new synth.
///
/// The synth is owned by the caller and should be freed by calling `deinit`.
pub fn init(gpa: std.mem.Allocator) !Synth {
    return .{
        .pitches = .init(gpa),
    };
}

/// Frees the synth.
///
/// The synth should not be used after this function is called.
pub fn deinit(self: *Synth, gpa: std.mem.Allocator) void {
    self.sequence.deinit(gpa);
    self.pitches.deinit();
}

/// Iterates the synth. Unless `self.is_paused`, the synth will synthesize audio
/// into `output`.
pub fn iter(self: *Synth, gpa: std.mem.Allocator, output: AudioBuffer, frame_rate: u32) !void {
    _ = gpa;

    // Generates audio

    if (self.is_paused) return;

    var frame_index: u32 = 0;
    while (frame_index < output.frame_count) : (frame_index += 1) {
        // Updates

        if (self.frames_left_in_tick == 0)
            try self.advance(frame_rate);

        // Synthesizes

        const frame_count = @min(self.frames_left_in_tick, output.frame_count - frame_index);

        self.synthesize(output.slice(frame_index, frame_count), frame_rate, self.frames_synthesized);

        frame_index += frame_count;
        self.frames_synthesized += frame_count;
        self.frames_left_in_tick -= frame_count;
    }
}

/// Advances the synth forward by a tick.
fn advance(self: *Synth, frame_rate: u32) !void {
    self.ticks_left_in_delay -|= 1;
    try self.update(frame_rate);
}

/// Updates the synth's state, running the next instruction if necessary.
fn update(self: *Synth, frame_rate: u32) !void {
    self.frames_left_in_tick = frame_rate / tempo;

    if (self.ticks_left_in_delay == 0) {
        try self.run(self.sequence.events.items[self.index].instruction);
        self.index = (self.index + 1) % self.sequence.events.items.len;
        self.ticks_left_in_delay = self.sequence.events.items[self.index].delay;
    }
}

/// Synthesizes audio from the current state of the synth into `output`.
fn synthesize(self: Synth, output: AudioBuffer, frame_rate: u32, frame_offset: u32) void {
    const scale = 1 / @as(f32, @floatFromInt(self.pitches.count()));
    var pitch_iter = self.pitches.keyIterator();
    while (pitch_iter.next()) |pitch| {
        for (0..output.frame_count) |frame|
            for (0..output.channel_count) |channel| {
                const phase = @as(f32, @floatFromInt(frame_offset + frame)) * pitch_util.freq(pitch.*) / @as(f32, @floatFromInt(frame_rate));
                const phase_fract = phase - @trunc(phase);

                output.add(@intCast(frame), @intCast(channel), chip.pulse(phase_fract, 0.5) * scale);
            };
    }
}

/// Runs `instruction`.
fn run(self: *Synth, instruction: data.Instruction) !void {
    switch (instruction) {
        .start_note => |pitch| try self.pitches.put(pitch, {}),
        .end_note => |pitch| _ = self.pitches.remove(pitch),
    }
}

/// Resets the synth to its initial state.
pub fn reset(self: *Synth) void {
    self.index = 0;
    self.ticks_left_in_delay = 0;
    self.frames_left_in_tick = 0;
    self.frames_synthesized = 0;
    self.pitches.clearRetainingCapacity();
}
