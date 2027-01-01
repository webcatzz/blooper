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
pattern_id: ?Edit.Pattern.Id = null,

/// Indices of currently selected notes.
selected_notes: std.ArrayList(u16) = .empty,
/// Pending drag action.
pending_drag: DragAction = .{},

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

/// An action performed by a dragging gesture.
const DragAction = struct {
    action: enum { none, insert, move, resize_start, resize_end } = .none,
    initial_tick: u16 = undefined,
    initial_pitch: u7 = undefined,
    final_tick: u16 = undefined,
    final_pitch: u7 = undefined,

    fn tickDelta(self: DragAction) i17 {
        return @as(i17, self.final_tick) - @as(i17, self.initial_tick);
    }

    fn pitchDelta(self: DragAction) i8 {
        return @as(i8, self.final_pitch) - @as(i8, self.initial_pitch);
    }
};

/// Displays the pattern associated with `id` in the piano roll.
pub fn switchPattern(self: *PianoRoll, id: ?Edit.Pattern.Id) void {
    if (self.pattern_id == id) return;
    self.pattern_id = id;
    self.clearSelection();
}

/// Deinitializes the piano roll.
pub fn deinit(self: *PianoRoll, gpa: std.mem.Allocator) void {
    self.selected_notes.deinit(gpa);
}

// Drawing

/// Draws the piano roll.
pub fn draw(self: *const PianoRoll, ui: *Ui, ctx: *const Ctx, rect: math.Rect(i32)) void {
    const pattern_id = self.pattern_id orelse return;
    const scroll = self.scroll.trunc(i32);

    drawPianoKeyboard(ui, rect.x, rect.y, rect.h, scroll.y);

    const main_rect = rect.shrinkSide(.left, piano_keyboard_width);
    ui.clip(main_rect);
    ui.flag(main_rect, .{ .callback = .with(@constCast(self), respond) });

    for (ctx.edit.patterns.constPtr(pattern_id).notes.items) |note|
        drawNote(
            ui,
            widthFromTicks(note.first_tick) + main_rect.x - scroll.x,
            heightFromPitch(note.pitch) + main_rect.y - scroll.y,
            widthFromTicks(note.last_tick - note.first_tick),
        );

    const content_offset = main_rect.offset().sub(scroll);
    drawSelection(ui, self.selected_notes.items, pattern_id, ctx, content_offset);
    drawPendingDrag(ui, self.pending_drag, self.selected_notes.items, ctx.edit.patterns.constPtr(pattern_id), content_offset);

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

fn drawNote(ui: *Ui, x: i32, y: i32, w: i32) void {
    ui.queue.drawSprite9Patch(.section, .{ .x = x, .y = y, .w = w, .h = pitch_height });
}

fn drawSelection(ui: *Ui, selected_notes: []u16, pattern_id: Edit.Pattern.Id, ctx: *const Ctx, offset: math.Vec2(i32)) void {
    for (selected_notes) |index| {
        const note = ctx.edit.patterns.constPtr(pattern_id).notes.items[index];
        ui.outline(.{
            .x = widthFromTicks(note.first_tick) + offset.x,
            .y = heightFromPitch(note.pitch) + offset.y,
            .w = widthFromTicks(note.duration()),
            .h = pitch_height,
        });
    }
}

fn drawPendingDrag(ui: *Ui, drag: DragAction, selected_notes: []const u16, pattern: *const Edit.Pattern, offset: math.Vec2(i32)) void {
    ui.queue.setDither(.half);

    switch (drag.action) {
        .none => {},

        .insert => {
            ui.queue.drawSprite9Patch(.section_hover, .{
                .x = widthFromTicks(drag.initial_tick) + offset.x,
                .y = heightFromPitch(drag.initial_pitch) + offset.y,
                .w = widthFromTicks(drag.final_tick -| drag.initial_tick),
                .h = pitch_height,
            });
        },

        .move => for (selected_notes) |index| {
            const note = pattern.notes.items[index];
            ui.queue.drawSprite9Patch(.section_hover, .{
                .x = widthFromTicks(@max(0, note.first_tick + drag.tickDelta())) + offset.x,
                .y = heightFromPitch(@max(min_pitch, @min(max_pitch, note.pitch + drag.pitchDelta()))) + offset.y,
                .w = widthFromTicks(note.duration()),
                .h = pitch_height,
            });
        },

        .resize_start => for (selected_notes) |index| {
            const note = pattern.notes.items[index];
            ui.queue.drawSprite9Patch(.section_hover, .{
                .x = widthFromTicks(@max(0, note.first_tick + drag.tickDelta())) + offset.x,
                .y = heightFromPitch(drag.initial_pitch) + offset.y,
                .w = widthFromTicks(@max(0, note.duration() - drag.tickDelta())),
                .h = pitch_height,
            });
        },

        .resize_end => for (selected_notes) |index| {
            const note = pattern.notes.items[index];
            ui.queue.drawSprite9Patch(.section_hover, .{
                .x = widthFromTicks(note.first_tick) + offset.x,
                .y = heightFromPitch(drag.initial_pitch) + offset.y,
                .w = widthFromTicks(@max(0, note.duration() + drag.tickDelta())),
                .h = pitch_height,
            });
        },
    }

    ui.queue.setDither(.full);
}

// Responding

/// Called when the piano roll receives input.
fn respond(self: *PianoRoll, input: action.State, ctx: *Ctx, rect: math.Rect(i32)) !void {
    const pattern_id = self.pattern_id orelse return;

    switch (input.last_event) {
        .button => {
            if (input.wasJustActivated(.accept)) {
                const tick = ticksFromWidth(input.cursor_pos.x - rect.x + @as(i32, @trunc(self.scroll.x)));
                const pitch = pitchFromHeight(input.cursor_pos.y - rect.y + @as(i32, @trunc(self.scroll.y)));
                switch (pickTarget(ctx.edit.patterns.constPtr(pattern_id), .{ .tick = tick, .pitch = pitch })) {
                    .none => self.clearSelection(),

                    .note, .note_start, .note_end => |index| {
                        try self.selectNoteUnique(ctx.gpa, index);
                    },
                }
            } else if (input.wasJustDeactivated(.accept))
                try self.applyPendingDrag(ctx)
            else if (input.wasJustActivated(.cancel))
                self.clearSelection()
            else if (input.wasJustActivated(.remove))
                self.removeSelection(&ctx.edit);
        },

        .cursor => {
            if (input.isActive(.accept)) {
                const tick = ticksFromWidth(input.cursor_pos.x - rect.x + @as(i32, @trunc(self.scroll.x)));
                const pitch = pitchFromHeight(input.cursor_pos.y - rect.y + @as(i32, @trunc(self.scroll.y)));
                updateDrag(&self.pending_drag, ctx.edit.patterns.constPtr(pattern_id), .{ .tick = tick, .pitch = pitch });
            }
        },

        .scroll => |event| {
            self.scroll.x = @max(0, self.scroll.x - event.amount.x);
            self.scroll.y = @max(0, @min(self.scroll.y - event.amount.y, full_height));
        },

        else => {},
    }
}

// Sizing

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

/// Returns the full width of a piano roll displaying the given pattern.
fn fullW(pattern: *const Edit.Pattern) i32 {
    var last_tick: u16 = 0;
    for (pattern.notes.items) |note|
        last_tick = @max(last_tick, note.last_tick);
    return last_tick * tick_width;
}

// Cursor picking

/// Returns the cursor target at `offset`.
fn pickTarget(pattern: *const Edit.Pattern, coords: Coords) union(enum) {
    none: Coords,
    note: u16,
    note_start: u16,
    note_end: u16,
} {
    for (pattern.notes.items, 0..) |note, note_i|
        if (note.first_tick <= coords.tick and note.last_tick >= coords.tick and note.pitch == coords.pitch)
            return if (coords.tick - note.first_tick < note_edge_width / tick_width)
                .{ .note_start = @intCast(note_i) }
            else if (note.last_tick - coords.tick < note_edge_width / tick_width)
                .{ .note_end = @intCast(note_i) }
            else
                .{ .note = @intCast(note_i) };

    return .{ .none = .{ .tick = coords.tick, .pitch = coords.pitch } };
}

// Selection

/// Sets the note at `index` as the current selection.
fn selectNoteUnique(self: *PianoRoll, gpa: std.mem.Allocator, index: u16) !void {
    self.selected_notes.clearRetainingCapacity();
    try self.selected_notes.append(gpa, index);
}

/// Removes the note at `index` from the current selection.
fn deselectNote(self: *PianoRoll, index: u16) void {
    for (self.selected_notes.items, 0..) |selected_index, i|
        if (selected_index == index) {
            self.selected_notes.swapRemove(i);
            break;
        };
}

/// Clears all currently selected notes.
fn clearSelection(self: *PianoRoll) void {
    self.selected_notes.clearRetainingCapacity();
}

/// Removes all currently selected notes.
///
/// Asserts that the piano roll has a current pattern.
fn removeSelection(self: *PianoRoll, edit: *Edit) void {
    std.mem.sortUnstable(u16, self.selected_notes.items, {}, std.sort.desc(u16));
    for (self.selected_notes.items) |index|
        edit.removeNote(self.pattern_id orelse unreachable, index);
    self.clearSelection();
}

// Pending drag

/// Updates `drag` as if the cursor had moved to `offset`.
fn updateDrag(drag: *DragAction, pattern: *const Edit.Pattern, coords: Coords) void {
    switch (drag.action) {
        .none => {
            drag.initial_tick = coords.tick;
            drag.final_tick = coords.tick;
            drag.initial_pitch = coords.pitch;
            drag.final_pitch = coords.pitch;
            drag.action = switch (pickTarget(pattern, coords)) {
                .none => .insert,
                .note => .move,
                .note_start => .resize_start,
                .note_end => .resize_end,
            };
        },

        else => {
            drag.final_tick = coords.tick;
            drag.final_pitch = coords.pitch;
        },
    }
}

/// Applies the currently pending drag action.
fn applyPendingDrag(self: *PianoRoll, ctx: *Ctx) !void {
    switch (self.pending_drag.action) {
        .none => {},

        .insert => {
            const note_index = try ctx.edit.insertNote(self.pattern_id.?, .{
                .first_tick = self.pending_drag.initial_tick,
                .last_tick = @max(self.pending_drag.initial_tick, self.pending_drag.final_tick),
                .pitch = self.pending_drag.final_pitch,
            });
            try self.selectNoteUnique(ctx.gpa, note_index);
        },

        .move => for (self.selected_notes.items) |*index| {
            const note = &ctx.edit.patterns.constPtr(self.pattern_id.?).notes.items[index.*];
            index.* = ctx.edit.moveNote(
                self.pattern_id.?,
                index.*,
                @max(0, note.first_tick + self.pending_drag.tickDelta()),
                @max(min_pitch, note.pitch + self.pending_drag.pitchDelta()),
            );
        },

        .resize_start => for (self.selected_notes.items) |*index| {
            const note = &ctx.edit.patterns.constPtr(self.pattern_id.?).notes.items[index.*];
            index.* = ctx.edit.resizeNoteStart(
                self.pattern_id.?,
                index.*,
                @max(0, @min(note.first_tick + self.pending_drag.tickDelta(), note.last_tick)),
            );
        },

        .resize_end => for (self.selected_notes.items) |index| {
            const note = &ctx.edit.patterns.constPtr(self.pattern_id.?).notes.items[index];
            ctx.edit.resizeNoteEnd(
                self.pattern_id.?,
                index,
                @max(note.last_tick + self.pending_drag.tickDelta(), note.first_tick),
            );
        },
    }
    self.pending_drag.action = .none;
}
