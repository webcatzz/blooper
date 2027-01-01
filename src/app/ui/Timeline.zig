//! Allows editing a track's channels and sections.

const action = @import("../action.zig");
const core = @import("core");
const Ctx = @import("../Ctx.zig");
const Edit = @import("../Edit.zig");
const math = @import("math");
const std = @import("std");
const synth = @import("synth");
const Ui = @import("../Ui.zig");

const Timeline = @This();

/// The current scroll amount.
scroll: math.Vec2(f32) = .zero,
/// The width of the timeline's skeleton.
skeleton_width: i32 = 50,

/// Coordinates of currently selected sections.
selected_sections: std.ArrayList(Edit.Section.Coords) = .empty,
/// Pending drag action.
pending_drag: DragAction = .{},

/// The width used to represent a tick, in pixels.
const tick_width = 0.5;
/// The height of a channel, in pixels.
const channel_height = 10;
/// The maximum distance from the horizontal edges of a section that, when
/// receiving input, will begin resizing the section rather than moving it.
const section_edge_width = 2;
const top_bar_height = 10;

/// Coordinates in the timeline.
const Coords = struct { channel_index: u16, tick: u64 };

/// An action performed by a dragging gesture.
const DragAction = struct {
    action: enum { none, insert, move, resize_start, resize_end } = .none,
    initial_tick: u64 = undefined,
    final_tick: u64 = undefined,
    channel_index: u16 = undefined,

    fn tickOffset(self: DragAction) i65 {
        return @as(i65, self.final_tick) - @as(i65, self.initial_tick);
    }
};

/// Deinitializes the timeline.
pub fn deinit(self: *Timeline, gpa: std.mem.Allocator) void {
    self.selected_sections.deinit(gpa);
}

// Drawing

/// Draws the timeline.
pub fn draw(self: *const Timeline, ui: *Ui, ctx: *const Ctx, rect: math.Rect(i32)) void {
    drawSkeleton(ui, ctx, .{ .x = rect.x, .y = rect.y, .w = self.skeleton_width, .h = rect.h }, @trunc(self.scroll.y));
    self.drawBody(ui, ctx, .{ .x = rect.x + self.skeleton_width, .y = rect.y, .w = rect.w - self.skeleton_width, .h = rect.h });
}

/// Draws the list of channels.
fn drawSkeleton(ui: *Ui, ctx: *const Ctx, rect: math.Rect(i32), y_scroll: i32) void {
    drawSkeletonTopBar(ui, rect.x, rect.y, rect.w);

    const full_rect: math.Rect(i32) = .{ .x = rect.x, .y = rect.y + top_bar_height, .w = rect.w, .h = rect.h - top_bar_height };
    const main_rect = full_rect.shrink(.all(1));
    ui.clip(full_rect);

    const min_chan_i, const max_chan_i = visibleChannelRange(main_rect.h, y_scroll, @truncate(ctx.edit.channels.items.len));
    for (ctx.edit.channels.items[min_chan_i..max_chan_i], min_chan_i..) |chan, chan_i|
        drawSkeletonChannel(
            ui,
            chan,
            main_rect.x,
            main_rect.y - y_scroll + @as(i32, @intCast(chan_i)) * channel_height,
            main_rect.w,
        );

    ui.unclip();
}

fn drawSkeletonTopBar(ui: *Ui, x: i32, y: i32, width: i32) void {
    const search_x_inset = 2;
    const search_y_inset = 1;

    ui.queue.drawSpriteStretch(.panel_square, .{ .x = x, .y = y, .w = width, .h = top_bar_height });

    ui.iconButton(.{
        .icon = .icon_add,
        .x = x + search_x_inset,
        .y = y + search_y_inset,
        .callback = .wrap(respondAddChannelButton),
    });

    ui.field(.{
        .text = "",
        .placeholder = "Search",
        .x = x + search_x_inset + Ui.icon_size + 1,
        .y = y + search_y_inset,
        .width = width - search_x_inset * 2 - Ui.icon_size - 1,
        .callback = .noop,
    });
}

fn drawSkeletonChannel(ui: *Ui, chan: Edit.Channel, x: i32, y: i32, width: i32) void {
    const inset = 1;
    const icon_size = 8;
    const gap = 1;

    const icon_rect: math.Rect(i32) = .{ .x = x + inset, .y = y + inset, .w = icon_size, .h = icon_size };
    ui.queue.drawSprite9Patch(.panel, icon_rect);
    ui.queue.drawSprite(.icon_melody, icon_rect.offset());

    ui.field(.{
        .text = chan.name.items,
        .placeholder = "Name",
        .x = x + inset + icon_size + gap,
        .y = y + inset,
        .width = width - icon_size - gap - inset * 2,
        .callback = .noop,
    });
}

/// Draws the sections of each channel.
fn drawBody(self: *const Timeline, ui: *Ui, ctx: *const Ctx, rect: math.Rect(i32)) void {
    const scroll = self.scroll.trunc(i32);

    drawBodyTopBar(ui, rect.x, rect.y, rect.w, scroll.x);

    const full_rect: math.Rect(i32) = .{ .x = rect.x, .y = rect.y + top_bar_height, .w = rect.w, .h = rect.h - top_bar_height };
    const main_rect = full_rect.shrink(.all(1));
    ui.clip(full_rect);
    ui.flag(full_rect, .{ .callback = .with(@constCast(self), respondBody) });

    const min_chan_i, const max_chan_i = visibleChannelRange(main_rect.h, @trunc(self.scroll.y), @truncate(ctx.edit.channels.items.len));
    for (ctx.edit.channels.items[min_chan_i..max_chan_i], min_chan_i..) |chan, chan_i|
        drawBodyChannel(
            ui,
            ctx.edit,
            chan,
            main_rect.x,
            main_rect.y + @as(i32, @intCast(chan_i)) * channel_height - @as(i32, @trunc(self.scroll.y)),
            main_rect.w,
            scroll.x,
            chan_i % 2 == 1,
        );

    const content_offset = main_rect.offset().sub(scroll);
    drawSelection(ui, self.selected_sections.items, &ctx.edit, content_offset);
    drawPendingDrag(ui, &self.pending_drag, self.selected_sections.items, &ctx.edit, content_offset);

    ui.unclip();
}

fn drawBodyTopBar(ui: *Ui, x: i32, y: i32, width: i32, x_scroll: i32) void {
    const rect: math.Rect(i32) = .{ .x = x, .y = y, .w = width, .h = top_bar_height };

    ui.queue.drawSpriteStretch(.panel_square, rect);

    // try ui.clip(rect);

    _ = x_scroll;

    // ui.unclip();
}

fn drawBodyChannel(ui: *Ui, edit: Edit, chan: Edit.Channel, x: i32, y: i32, width: i32, x_scroll: i32, is_odd: bool) void {
    const min_tick = ticksFromWidth(x_scroll);
    const max_tick = ticksFromWidth(width) + min_tick;

    if (is_odd)
        ui.queue.drawSpriteRepeat(.dither_2, .{ .x = x, .y = y, .w = width, .h = channel_height });

    var sections = chan.sections.items;
    for (sections, 0..) |section, i|
        if (section.first_tick > max_tick) {
            sections.len = i;
            break;
        };

    for (sections) |section| {
        if (section.last_tick < min_tick) continue;
        drawSectionBase(
            ui,
            widthFromTicks(section.first_tick) + x - x_scroll,
            y,
            widthFromTicks(section.last_tick - section.first_tick),
        );
    }

    switch (chan.type) {
        .melody => for (sections) |section| {
            if (section.last_tick < min_tick) continue;
            drawPatternNotes(
                ui,
                edit.patterns.get(section.data.melody.pattern_id),
                @intCast(section.last_tick - section.first_tick),
                .{
                    .x = widthFromTicks(section.first_tick) + x - x_scroll,
                    .y = y + 1,
                    .w = widthFromTicks(section.last_tick - section.first_tick),
                    .h = channel_height - 2,
                },
            );
        },
    }
}

/// Draws a blank section.
fn drawSectionBase(ui: *Ui, x: i32, y: i32, width: i32) void {
    ui.queue.drawSprite9Patch(.section, .{ .x = x, .y = y, .w = width, .h = channel_height });
}

/// Draws notes from `pattern` in `rect`.
fn drawPatternNotes(ui: *Ui, pattern: Edit.Pattern, max_tick: u16, rect: math.Rect(i32)) void {
    const notes = pattern.sliceMaxFirstTick(max_tick);
    if (notes.len == 0) return;

    ui.clip(rect);

    var min_pitch = notes[0].pitch;
    var max_pitch = min_pitch;
    for (notes[1..]) |note| {
        min_pitch = @min(min_pitch, note.pitch);
        max_pitch = @max(max_pitch, note.pitch);
    }
    const pitch_height = @as(f32, @floatFromInt(rect.h)) / (max_pitch - min_pitch + 1);
    const pitch_height_ceil: i32 = @ceil(pitch_height);

    for (notes) |note|
        ui.queue.drawSprite9Patch(.blank, .{
            .x = widthFromTicks(note.first_tick) + rect.x,
            .y = @as(i32, @trunc((max_pitch - note.pitch) * pitch_height)) + rect.y,
            .w = widthFromTicks(note.last_tick - note.first_tick),
            .h = pitch_height_ceil,
        });

    ui.unclip();
}

/// Outlines the current selection.
fn drawSelection(ui: *Ui, selected_sections: []const Edit.Section.Coords, edit: *const Edit, offset: math.Vec2(i32)) void {
    for (selected_sections) |coords| {
        const section = edit.channels.items[coords.channel_index].sections.items[coords.section_index];
        ui.outline(.{
            .x = widthFromTicks(section.first_tick) + offset.x,
            .y = heightFromChannelCount(coords.channel_index) + offset.y,
            .w = widthFromTicks(section.last_tick - section.first_tick),
            .h = channel_height,
        });
    }
}

/// Draws a pending drag action.
fn drawPendingDrag(ui: *Ui, drag: *const DragAction, selected_sections: []const Edit.Section.Coords, edit: *const Edit, offset: math.Vec2(i32)) void {
    ui.queue.setDither(.half);

    switch (drag.action) {
        .none => {},

        .insert => {
            ui.queue.drawSprite9Patch(.section_hover, .{
                .x = widthFromTicks(drag.initial_tick) + offset.x,
                .y = heightFromChannelCount(drag.channel_index) + offset.y,
                .w = widthFromTicks(drag.final_tick -| drag.initial_tick),
                .h = channel_height,
            });
        },

        .move => for (selected_sections) |coords| {
            const section = edit.channels.items[coords.channel_index].sections.items[coords.section_index];
            ui.queue.drawSprite9Patch(.section_hover, .{
                .x = widthFromTicks(@max(0, section.first_tick + drag.tickOffset())) + offset.x,
                .y = heightFromChannelCount(coords.channel_index) + offset.y,
                .w = widthFromTicks(section.duration()),
                .h = channel_height,
            });
        },

        .resize_start => for (selected_sections) |coords| {
            const section = edit.channels.items[coords.channel_index].sections.items[coords.section_index];
            ui.queue.drawSprite9Patch(.section_hover, .{
                .x = widthFromTicks(@max(0, section.first_tick + drag.tickOffset())) + offset.x,
                .y = heightFromChannelCount(coords.channel_index) + offset.y,
                .w = widthFromTicks(@max(0, section.duration() - drag.tickOffset())),
                .h = channel_height,
            });
        },

        .resize_end => for (selected_sections) |coords| {
            const section = edit.channels.items[coords.channel_index].sections.items[coords.section_index];
            ui.queue.drawSprite9Patch(.section_hover, .{
                .x = widthFromTicks(section.first_tick) + offset.x,
                .y = heightFromChannelCount(coords.channel_index) + offset.y,
                .w = widthFromTicks(@max(0, section.duration() + drag.tickOffset())),
                .h = channel_height,
            });
        },
    }

    ui.queue.setDither(.full);
}

// Responding

/// Called when the timeline body receives input.
pub fn respondBody(self: *Timeline, input: action.State, ctx: *Ctx, rect: math.Rect(i32)) !void {
    switch (input.last_event) {
        .button => {
            if (input.wasJustActivated(.accept)) {
                const tick = ticksFromWidth(input.cursor_pos.x - rect.x + @as(i32, @trunc(self.scroll.x)));
                const channel_index = channelCountFromHeight(input.cursor_pos.y - rect.y + @as(i32, @trunc(self.scroll.y)));
                switch (pickTarget(&ctx.edit, .{ .channel_index = channel_index, .tick = tick })) {
                    .none, .channel => try self.clearSelection(ctx),

                    .section, .section_start, .section_end => |coords| {
                        try self.selectSectionUnique(ctx, coords);
                    },
                }
            } else if (input.wasJustDeactivated(.accept))
                try self.applyPendingDrag(ctx)
            else if (input.wasJustActivated(.cancel))
                try self.clearSelection(ctx)
            else if (input.wasJustActivated(.remove))
                try self.removeSelection(ctx);
        },

        .cursor => {
            if (input.isActive(.accept)) {
                const tick = ticksFromWidth(input.cursor_pos.x - rect.x + @as(i32, @trunc(self.scroll.x)));
                const channel_index = channelCountFromHeight(input.cursor_pos.y - rect.y + @as(i32, @trunc(self.scroll.y)));
                updateDrag(&self.pending_drag, &ctx.edit, .{ .channel_index = channel_index, .tick = tick });
            }
        },

        .scroll => |event| {
            self.scroll.x = @max(0, self.scroll.x - event.amount.x);
            self.scroll.y = @max(0, @min(self.scroll.y - event.amount.y, @as(f32, @floatFromInt(fullH(&ctx.edit)))));
        },

        else => {},
    }
}

/// Called when the add channel button receives input.
fn respondAddChannelButton(_: *void, input: action.State, ctx: *Ctx, _: math.Rect(i32)) !void {
    if (input.wasJustActivated(.accept))
        try ctx.edit.insertChannel(@intCast(ctx.edit.channels.items.len), .{});
}

// Sizing

/// Converts the given width to a duration in ticks.
///
/// Negative widths are converted to their absolute value.
fn ticksFromWidth(width: i32) u64 {
    return @trunc(@as(f32, @floatFromInt(@abs(width))) / tick_width);
}

/// Converts the given duration to a width.
fn widthFromTicks(ticks: u64) i32 {
    return @trunc(@as(f32, @floatFromInt(ticks)) * tick_width);
}

/// Converts `height` to a number of channels.
fn channelCountFromHeight(height: i32) u16 {
    return @intCast(@divTrunc(height, channel_height));
}

/// Converts the `channel_count` to a height.
fn heightFromChannelCount(channel_count: u16) i32 {
    return @as(i32, channel_count) * channel_height;
}

/// Returns the full width of a timeline displaying the given track.
fn fullW(track: *const Edit) i32 {
    var last_tick: u64 = 0;
    for (track.channels.items) |chan|
        for (chan.sections.items) |sect| {
            last_tick = @max(last_tick, sect.last_tick);
        };
    return last_tick * tick_width;
}

/// Returns the full height of a timeline displaying the given track.
fn fullH(track: *const Edit) i32 {
    return @as(i32, @intCast(track.channels.items.len)) * channel_height;
}

/// Returns the minimum and maximum indices of visible channels.
fn visibleChannelRange(height: i32, y_scroll: i32, max_i: u16) struct { u16, u16 } {
    const min_chan_i: u16 = @intCast(@divTrunc(y_scroll, channel_height));
    const max_chan_i = min_chan_i + @as(u16, @intCast(@divTrunc(height, channel_height))) + 1;
    return .{ @min(min_chan_i, max_i), @min(max_chan_i, max_i) };
}

// Cursor picking

/// Returns the cursor target at `coords`.
fn pickTarget(track: *const Edit, coords: Coords) union(enum) {
    none,
    channel: struct { channel_index: u16, tick: u64 },
    section: Edit.Section.Coords,
    section_start: Edit.Section.Coords,
    section_end: Edit.Section.Coords,
} {
    if (coords.channel_index >= track.channels.items.len)
        return .none;

    const channel = track.channels.items[coords.channel_index];
    for (channel.sections.items, 0..) |section, section_index|
        if (section.first_tick <= coords.tick and section.last_tick >= coords.tick)
            return if (coords.tick - section.first_tick < section_edge_width / tick_width)
                .{ .section_start = .{ .channel_index = coords.channel_index, .section_index = @intCast(section_index) } }
            else if (section.last_tick - coords.tick < section_edge_width / tick_width)
                .{ .section_end = .{ .channel_index = coords.channel_index, .section_index = @intCast(section_index) } }
            else
                .{ .section = .{ .channel_index = coords.channel_index, .section_index = @intCast(section_index) } };

    return .{ .channel = .{ .channel_index = coords.channel_index, .tick = coords.tick } };
}

// Selection

/// Sets the section at `coords` as the current selection.
fn selectSectionUnique(self: *Timeline, ctx: *Ctx, coords: Edit.Section.Coords) !void {
    self.selected_sections.clearRetainingCapacity();
    try self.selected_sections.append(ctx.gpa, coords);

    try ctx.notify(.{ .timeline_section_selected = coords });
}

/// Removes the section at `coords` from the current selection.
fn deselectSection(self: *Timeline, ctx: *Ctx, coords: Edit.Section.Coords) !void {
    for (self.selected_sections.items, 0..) |selected_coords, i|
        if (selected_coords == coords) {
            self.selected_sections.swapRemove(i);
            break;
        };

    try ctx.notify(.timeline_section_deselected);
}

/// Clears all currently selected sections.
fn clearSelection(self: *Timeline, ctx: *Ctx) !void {
    self.selected_sections.clearRetainingCapacity();
    try ctx.notify(.timeline_section_deselected);
}

/// Removes all currently selected sections.
fn removeSelection(self: *Timeline, ctx: *Ctx) !void {
    std.mem.sortUnstable(Edit.Section.Coords, self.selected_sections.items, {}, struct {
        fn lessThan(_: void, a: Edit.Section.Coords, b: Edit.Section.Coords) bool {
            return a.channel_index > b.channel_index and a.section_index > b.section_index;
        }
    }.lessThan);
    for (self.selected_sections.items) |coords|
        ctx.edit.removeSection(coords.channel_index, coords.section_index);
    try self.clearSelection(ctx);
}

// Pending drag

/// Updates `drag` as if the cursor had moved to `offset`.
fn updateDrag(drag: *DragAction, edit: *const Edit, coords: Coords) void {
    switch (drag.action) {
        .none => {
            drag.initial_tick = coords.tick;
            drag.final_tick = coords.tick;
            drag.channel_index = coords.channel_index;
            drag.action = switch (pickTarget(edit, coords)) {
                .none => return,
                .channel => .insert,
                .section => .move,
                .section_start => .resize_start,
                .section_end => .resize_end,
            };
        },

        else => drag.final_tick = coords.tick,
    }
}

/// Applies the currently pending drag action.
fn applyPendingDrag(self: *Timeline, ctx: *Ctx) !void {
    switch (self.pending_drag.action) {
        .none => {},

        .insert => {
            const section_index = try ctx.edit.insertSection(
                self.pending_drag.channel_index,
                self.pending_drag.initial_tick,
                @max(self.pending_drag.initial_tick, self.pending_drag.final_tick),
            );
            try self.selectSectionUnique(ctx, .{ .channel_index = self.pending_drag.channel_index, .section_index = section_index });
        },

        .move => for (self.selected_sections.items) |*coords| {
            const section = &ctx.edit.channels.items[coords.channel_index].sections.items[coords.section_index];
            coords.section_index = ctx.edit.moveSection(
                coords.channel_index,
                coords.section_index,
                @max(0, section.first_tick + self.pending_drag.tickOffset()),
            );
        },

        .resize_start => for (self.selected_sections.items) |*coords| {
            const section = &ctx.edit.channels.items[coords.channel_index].sections.items[coords.section_index];
            coords.section_index = ctx.edit.resizeSectionStart(
                coords.channel_index,
                coords.section_index,
                @max(0, @min(section.first_tick + self.pending_drag.tickOffset(), section.last_tick)),
            );
        },

        .resize_end => for (self.selected_sections.items) |coords| {
            const section = &ctx.edit.channels.items[coords.channel_index].sections.items[coords.section_index];
            ctx.edit.resizeSectionEnd(
                coords.channel_index,
                coords.section_index,
                @max(section.last_tick + self.pending_drag.tickOffset(), section.first_tick),
            );
        },
    }
    self.pending_drag.action = .none;
}
