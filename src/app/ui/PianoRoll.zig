//! Allows editing a pattern in a track.

const action = @import("../action.zig");
const core = @import("core");
const Ctx = @import("../Ctx.zig");
const Edit = @import("../Edit.zig");
const math = @import("math");
const slot_map = @import("slot_map");
const std = @import("std");
const Synth = @import("Synth");
const Ui = @import("../Ui.zig");

const PianoRoll = @This();

scroll: math.Vec2(f32) = .{ .y = (Synth.pitch.c4 - min_pitch) * pitch_height },
selection: Selection = .none,
pattern_id: ?Edit.Pattern.Id = null,

/// The width used to represent a tick, in pixels.
const tick_width = 1;
/// The height used to represent a pitch, in pixels.
const pitch_height = 6;
/// The minimum pitch permitted by the piano roll.
const min_pitch = 0;
/// The maximum pitch permitted by the piano roll.
const max_pitch = 127;
/// The full height of the piano roll.
const full_height = (max_pitch - min_pitch) * pitch_height;
/// The width of a note's resize handles, in pixels.
const note_edge_width = 2;
/// The width of the piano keyboard.
const piano_keyboard_width = core.render.Sprite.piano_key_white.info().rect.w;

/// Coordinates in the pattern.
const Coords = struct { tick: u16, pitch: u7 };

/// A target of a cursor.
const Target = union(enum) {
    none: Coords,
    note: u16,
    note_start: u16,
    note_end: u16,
};

/// A user selection.
const Selection = union(enum) {
    none,
    note: u16,
    note_start: u16,
    note_end: u16,
};

/// Converts `width` to a duration in ticks.
///
/// Assumes `width` is positive.
fn ticksFromWidth(width: i32) u16 {
    return @trunc(@as(f32, @floatFromInt(@abs(width))) / tick_width);
}

/// Converts the duration `ticks` to a width.
fn widthFromTicks(ticks: u16) i32 {
    return @trunc(@as(f32, ticks) * tick_width);
}

/// Converts `height` to a difference in pitch.
///
/// Assumes `height` is positive.
fn pitchFromHeight(height: i32) u7 {
    return @intCast(max_pitch -| @max(@divTrunc(height, pitch_height), min_pitch));
}

/// Converts `pitch` to a height.
fn heightFromPitch(pitch: u7) i32 {
    return @as(i32, max_pitch - pitch) * pitch_height;
}

/// Displays the pattern with `id` in the piano roll.
pub fn switchPattern(self: *PianoRoll, id: ?Edit.Pattern.Id) void {
    if (self.pattern_id == id) return;
    self.pattern_id = id;
    self.selection = .none;
}

/// Draws the piano roll.
pub fn draw(self: *const PianoRoll, ui: *Ui, ctx: Ctx, rect: math.Rect(i32)) void {
    const pat_id = self.pattern_id orelse return;
    const scroll = self.scroll.trunc(i32);

    drawPianoKeyboard(ui, rect.x, rect.y, rect.h, scroll.y);

    const main_rect = rect.shrinkSide(.left, piano_keyboard_width);
    ui.clip(main_rect);
    ui.flag(main_rect, .{ .callback = .with(@constCast(self), respondBody) });

    for (ctx.edit.patterns.constPtr(pat_id).notes.items) |note|
        drawNote(ui, .{
            .x = widthFromTicks(note.first_tick) + main_rect.x - scroll.x,
            .y = heightFromPitch(note.pitch) + main_rect.y - scroll.y,
            .w = widthFromTicks(note.last_tick - note.first_tick),
            .h = pitch_height,
        });

    drawSelection(ui, self.selection, ctx, pat_id, main_rect, scroll);

    ui.unclip();
}

fn drawPianoKeyboard(ui: *Ui, x: i32, y: i32, height: i32, y_scroll: i32) void {
    ui.clip(.{ .x = x, .y = y, .w = piano_keyboard_width, .h = height });

    const high_pitch = pitchFromHeight(y_scroll);
    const key_count = @min(@as(u8, @intCast(@divTrunc(height, pitch_height))), high_pitch);
    var key_index: u8 = 0;
    while (key_index <= key_count) : (key_index += 1) {
        const key_y = y + key_index * pitch_height - @mod(y_scroll, pitch_height);
        const pitch = high_pitch - key_index;

        ui.queue.drawSprite(switch (Synth.pitch.color(pitch)) {
            .black => .piano_key_black,
            .white => .piano_key_white,
        }, .{ .x = x, .y = key_y });

        if (Synth.pitch.class(pitch) == .c) {
            var pitch_name_buf: [4]u8 = undefined;
            const pitch_name = Synth.pitch.name(pitch, &pitch_name_buf);
            ui.queue.drawText(pitch_name, .{ .x = x, .y = key_y });
        }
    }

    ui.unclip();
}

fn drawNote(ui: *Ui, rect: math.Rect(i32)) void {
    ui.queue.drawSprite9Patch(.section, rect);
}

fn drawSelection(ui: *Ui, selection: Selection, ctx: Ctx, pattern_id: Edit.Pattern.Id, rect: math.Rect(i32), scroll: math.Vec2(i32)) void {
    switch (selection) {
        .none => {},

        .note, .note_start, .note_end => |note_index| {
            const note = ctx.edit.patterns.constPtr(pattern_id).notes.items[note_index];
            ui.outline(.{
                .x = widthFromTicks(note.first_tick) + rect.x - scroll.x,
                .y = heightFromPitch(note.pitch) + rect.y - scroll.y,
                .w = widthFromTicks(note.last_tick - note.first_tick),
                .h = pitch_height,
            });
        },
    }
}

fn respondBody(self: *PianoRoll, input: action.State, ctx: *Ctx, rect: math.Rect(i32)) !void {
    const pat_id = self.pattern_id orelse return;

    switch (input.last_event) {
        .button => {
            if (input.wasJustActivated(.accept))
                switch (self.pick(ctx.edit.patterns.get(pat_id), input.cursor_pos, rect.offset())) {
                    .none => |target| {
                        const note_i = try ctx.edit.insertNote(pat_id, .{
                            .first_tick = target.tick,
                            .last_tick = target.tick + 64,
                            .pitch = target.pitch,
                        });
                        self.selection = .{ .note_end = note_i };
                    },

                    .note => |target| self.selection = .{ .note = target },
                    .note_start => |target| self.selection = .{ .note_start = target },
                    .note_end => |target| self.selection = .{ .note_end = target },
                }
            else if (input.wasJustActivated(.remove))
                switch (self.selection) {
                    .none => {},

                    .note, .note_start, .note_end => |note_i| {
                        ctx.edit.removeNote(pat_id, note_i);
                        self.selection = .none;
                    },
                };
        },

        .cursor => {
            if (input.isActive(.accept))
                switch (self.selection) {
                    .note => |note_i| {
                        const note = &ctx.edit.patterns.ptr(pat_id).notes.items[note_i];
                        note.pitch = pitchFromHeight(input.cursor_pos.y - rect.y + @as(i32, @trunc(self.scroll.y)));
                        if (input.cursor_motion.x < 0) {
                            const tick_offset = @min(note.first_tick, ticksFromWidth(input.cursor_motion.x));
                            note.first_tick -= tick_offset;
                            note.last_tick -= tick_offset;
                        } else {
                            const tick_offset = ticksFromWidth(input.cursor_motion.x);
                            note.first_tick += tick_offset;
                            note.last_tick += tick_offset;
                        }
                    },

                    .note_start => |note_i| {
                        const note = &ctx.edit.patterns.constPtr(pat_id).notes.items[note_i];
                        note.first_tick = @min(note.last_tick, ticksFromWidth(input.cursor_pos.x - rect.x + @as(i32, @trunc(self.scroll.x))));
                    },

                    .note_end => |note_i| {
                        const note = &ctx.edit.patterns.constPtr(pat_id).notes.items[note_i];
                        note.last_tick = @max(note.first_tick, ticksFromWidth(input.cursor_pos.x - rect.x + @as(i32, @trunc(self.scroll.x))));
                    },

                    else => {},
                };
        },

        .scroll => |event| {
            self.scroll.x = @max(0, self.scroll.x - event.amount.x);
            self.scroll.y = @max(0, @min(full_height, self.scroll.y - event.amount.y));
        },

        else => {},
    }
}

/// Returns the full width of a piano roll displaying the given pattern.
fn fullW(pattern: Synth.Track.Pattern) i32 {
    var last_tick: u64 = 0;
    for (pattern.notes) |note|
        last_tick = @max(last_tick, note.last_tick);

    return @trunc(@as(f32, @floatFromInt(last_tick)) * tick_width);
}

/// Returns the cursor target at the given position.
fn pick(self: PianoRoll, pat: Edit.Pattern, pos: math.Vec2(i32), off: math.Vec2(i32)) Target {
    const tick = ticksFromWidth(pos.x - off.x + @as(i32, @trunc(self.scroll.x)));
    const pitch = pitchFromHeight(pos.y - off.y + @as(i32, @trunc(self.scroll.y)));

    for (pat.notes.items, 0..) |note, note_i|
        if (note.first_tick <= tick and note.last_tick >= tick and note.pitch == pitch)
            return if (tick - note.first_tick < note_edge_width / tick_width)
                .{ .note_start = @intCast(note_i) }
            else if (note.last_tick - tick < note_edge_width / tick_width)
                .{ .note_end = @intCast(note_i) }
            else
                .{ .note = @intCast(note_i) };

    return .{ .none = .{ .tick = tick, .pitch = pitch } };
}
