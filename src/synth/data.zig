const std = @import("std");

pub const Track = struct {
    tempo: u16 = 450,
    sections: std.ArrayList(Section),

    pub fn deinit(self: *Track, gpa: std.mem.Allocator) void {
        for (self.sections.items) |section|
            section.deinit(gpa);
        self.sections.deinit(gpa);
    }
};

pub const Section = struct {
    commands: std.ArrayList(Command),

    pub fn deinit(self: *Section, gpa: std.mem.Allocator) void {
        self.commands.deinit(gpa);
    }
};

pub const Command = union(enum) {
    /// Waits for a duration in ticks.
    wait: u32,

    start_note: struct { id: Id, pitch: u7, volume: u4 },
    end_note: Id,
};

pub const Id = enum(u16) { _ };
