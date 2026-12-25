//! Audio.

const sokol = @import("sokol");
const std = @import("std");

/// Returns the current sample rate.
pub fn sampleRate() u32 {
    return @intCast(sokol.audio.sampleRate());
}

/// Returns the current number of channels.
pub fn channelCount() u32 {
    return @intCast(sokol.audio.channels());
}
