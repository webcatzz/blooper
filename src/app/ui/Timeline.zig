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
/// The current user selection.
sel: Selection = .none,

/// The width of the timeline's skeleton.
skeleton_width: i32 = 50,

/// The width used to represent a tick, in pixels.
const tick_width = 0.5;
/// The height of a channel, in pixels.
const channel_height = 10;
/// The maximum distance from the horizontal edges of a section that, when
/// receiving input, will begin resizing the section rather than moving it.
const sect_edge_width = 2;
const top_bar_height = 10;

/// A position in a channel.
const ChannelPos = struct { chan_i: u16, tick: u64 };
/// Coordinates of a section.
const SectionCoords = struct { channel_index: u16, section_index: u16 };

/// A target of a cursor.
const Target = union(enum) {
    none,
    chan: ChannelPos,
    sect: SectionCoords,
    sect_start: SectionCoords,
    sect_end: SectionCoords,
};

/// A user selection.
const Selection = union(enum) {
    none,
    sect: SectionCoords,
    sect_start: SectionCoords,
    sect_end: SectionCoords,
};

/// Converts the given width to a duration in ticks.
///
/// Negative widths are converted to their absolute value.
fn ticksFromWidth(w: i32) u64 {
    return @trunc(@as(f32, @floatFromInt(@abs(w))) / tick_width);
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

/// Draws the timeline.
pub fn draw(self: *const Timeline, ui: *Ui, ctx: Ctx, rect: math.Rect(i32)) void {
    drawSkeleton(ui, ctx, .{ .x = rect.x, .y = rect.y, .w = self.skeleton_width, .h = rect.h }, @trunc(self.scroll.y));
    self.drawBody(ui, ctx, .{ .x = rect.x + self.skeleton_width, .y = rect.y, .w = rect.w - self.skeleton_width, .h = rect.h });

    // try ui.addScrollbars(
    //     self.scroll.trunc(i32),
    //     .{ .x = fullW(ctx.edit), .y = fullH(ctx.edit) },
    //     .wrapCtx(@constCast(self), respondVScrollbar),
    //     .wrapCtx(@constCast(self), respondHScrollbar),
    // );

    // try ui.inset();
    // try ui.flag(.{
    //     .x = ui.rect.x + chan_tab_w,
    //     .y = ui.rect.y,
    //     .w = ui.rect.w - chan_tab_w,
    //     .h = ui.rect.h,
    // }, .wrapCtx(@constCast(self), respond));
    // try ui.clip(ui.rect);

    // const min_chan_i: u16 = @trunc(self.scroll.y / chan_h);
    // const max_chan_i = @min(min_chan_i + @as(u16, @intCast(@divTrunc(ui.rect.h, chan_h))) + 1, ctx.edit.chans.items.len);

    // const rect = ui.rect;

    // for (ctx.edit.chans.items[min_chan_i..max_chan_i], min_chan_i..) |chan, chan_i| {
    //     const y = self.yFromChannel(@intCast(chan_i), rect.y);

    //     // Draws channel tab

    //     const tab_rect: math.Rect(i32) = .{
    //         .x = rect.x,
    //         .y = y,
    //         .w = chan_tab_w,
    //         .h = chan_h,
    //     };

    //     try ui.queue.drawSprite9Patch(.chan_tab, tab_rect);
    //     try ui.queue.drawSprite(.chan_icon_note, tab_rect.pos().add(tab_rect.size().sub(core.render.Sprite.info.get(.chan_icon_note).rect.size().coerce(i32)).divTrunc(.all(2))));
    //     try ui.flag(tab_rect, .noop);

    //     // Draws sections

    //     try ui.clip(.{
    //         .x = rect.x + chan_tab_w,
    //         .y = y,
    //         .w = rect.w - chan_tab_w,
    //         .h = chan_h,
    //     });

    //     for (chan.sects.items) |sect| {
    //         const x = chan_tab_w + self.xFromTick(sect.first_tick, rect.x);
    //         const sect_w = widthFromTicks(sect.last_tick - sect.first_tick);

    //         try ui.queue.drawSprite9Patch(.sect_red, .{
    //             .x = x,
    //             .y = y,
    //             .w = sect_w,
    //             .h = chan_h,
    //         });

    //         // const notes = ctx.edit.patterns[sect.pat_i].notes;
    //         // if (notes.len == 0) continue;

    //         // var min_pitch = notes[0].pitch;
    //         // var max_pitch = min_pitch;
    //         // for (notes[1..]) |note| {
    //         //     min_pitch = @min(min_pitch, note.pitch);
    //         //     max_pitch = @max(max_pitch, note.pitch);
    //         // }

    //         // const inner_y = y + 3;
    //         // const inner_h = chan_h - 6;
    //         // const pitch_height = inner_h / (@as(f32, max_pitch - min_pitch) + 1);

    //         // try ui.clip(.{
    //         //     .x = x,
    //         //     .y = inner_y,
    //         //     .w = sect_w,
    //         //     .h = inner_h,
    //         // });

    //         // for (notes) |note|
    //         //     if (note.first_tick <= sect.last_tick - sect.first_tick)
    //         //         try ui.queue.drawSprite9Patch(.sect_note_red, .{
    //         //             .x = x + widthFromTicks(note.first_tick),
    //         //             .y = inner_y + @as(i32, @trunc((max_pitch - note.pitch) * pitch_height)),
    //         //             .w = widthFromTicks(note.last_tick - note.first_tick),
    //         //             .h = @ceil(pitch_height),
    //         //         });

    //         // try ui.unclip();
    //     }

    //     try ui.unclip();
    // }

    // // Draws selection outline

    // switch (self.sel) {
    //     .none => {},

    //     .sect, .sect_start, .sect_end => |coords| {
    //         const sect = ctx.edit.chans.items[coords.chan_i].sects.items[coords.sect_i];
    //         try ui.queue.drawSprite9Patch(.outline, .{
    //             .x = chan_tab_w + self.xFromTick(sect.first_tick, rect.x) - 2,
    //             .y = self.yFromChannel(coords.chan_i, rect.y) - 2,
    //             .w = widthFromTicks(sect.last_tick - sect.first_tick) + 4,
    //             .h = chan_h + 4,
    //         });
    //     },
    // }
}

/// Draws the list of channels.
fn drawSkeleton(ui: *Ui, ctx: Ctx, rect: math.Rect(i32), y_scroll: i32) void {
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
        .callback = .wrap(struct {
            fn callback(_: *void, input: action.State, ctx: *Ctx, _: math.Rect(i32)) !void {
                if (input.wasJustActivated(.accept))
                    try ctx.edit.insertChannel(@intCast(ctx.edit.channels.items.len), .{});
            }
        }.callback),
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
fn drawBody(
    self: *const Timeline,
    ui: *Ui,
    ctx: Ctx,
    rect: math.Rect(i32),
) void {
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

    drawBodySelection(ui, self.sel, ctx, main_rect.offset().sub(scroll));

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
    const max_tick = ticksFromWidth(width);

    if (is_odd)
        ui.queue.drawSpriteRepeat(.dither_2, .{ .x = x, .y = y, .w = width, .h = channel_height });

    var sections = chan.sections.items[chan.partition(min_tick)..];
    for (sections, 0..) |section, i|
        if (section.first_tick > max_tick) {
            sections.len = i;
            break;
        };

    for (sections) |section|
        drawBodySection(
            ui,
            widthFromTicks(section.first_tick) + x - x_scroll,
            y,
            widthFromTicks(section.last_tick - section.first_tick),
        );

    switch (chan.type) {
        .melody => for (sections) |section|
            drawBodySectionPattern(
                ui,
                edit.patterns.get(section.data.pattern_id),
                section.first_tick,
                section.last_tick,
                .{
                    .x = widthFromTicks(section.first_tick) + x - x_scroll,
                    .y = y + 1,
                    .w = widthFromTicks(section.last_tick - section.first_tick),
                    .h = channel_height - 2,
                },
            ),
    }
}

fn drawBodySection(ui: *Ui, x: i32, y: i32, width: i32) void {
    ui.queue.drawSprite9Patch(.section, .{ .x = x, .y = y, .w = width, .h = channel_height });
}

fn drawBodySectionPattern(ui: *Ui, pattern: Edit.Pattern, first_tick: u64, last_tick: u64, rect: math.Rect(i32)) void {
    const notes = pattern.slice(0, @intCast(last_tick - first_tick));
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

fn drawBodySelection(ui: *Ui, selection: Selection, ctx: Ctx, offset: math.Vec2(i32)) void {
    switch (selection) {
        .none => {},

        .sect, .sect_start, .sect_end => |coords| {
            const section = ctx.edit.channels.items[coords.channel_index].sections.items[coords.section_index];
            ui.outline(.{
                .x = widthFromTicks(section.first_tick) + offset.x,
                .y = heightFromChannelCount(coords.channel_index) + offset.y,
                .w = widthFromTicks(section.last_tick - section.first_tick),
                .h = channel_height,
            });
        },
    }
}

/// Returns the minimum and maximum indices of visible channels.
fn visibleChannelRange(height: i32, y_scroll: i32, max_i: u16) struct { u16, u16 } {
    const min_chan_i: u16 = @intCast(@divTrunc(y_scroll, channel_height));
    const max_chan_i = min_chan_i + @as(u16, @intCast(@divTrunc(height, channel_height))) + 1;
    return .{ @min(min_chan_i, max_i), @min(max_chan_i, max_i) };
}

/// Called when the timeline receives input.
pub fn respondBody(self: *Timeline, input: action.State, ctx: *Ctx, rect: math.Rect(i32)) !void {
    switch (input.last_event) {
        .button => {
            if (input.wasJustActivated(.accept))
                switch (self.pick(ctx.edit, input.cursor_pos, rect.offset())) {
                    .none => self.sel = .none,

                    .chan => |chan_pos| {
                        const sect_i = try ctx.edit.insertSection(chan_pos.chan_i, .{
                            .first_tick = chan_pos.tick,
                            .last_tick = chan_pos.tick + 64,
                            .data = switch (ctx.edit.channels.items[chan_pos.chan_i].type) {
                                .melody => .{ .pattern_id = try ctx.edit.addPattern(.{}) },
                            },
                        });
                        self.sel = .{ .sect_end = .{ .channel_index = chan_pos.chan_i, .section_index = sect_i } };
                    },

                    .sect => |sect_coords| self.sel = .{ .sect = sect_coords },
                    .sect_start => |sect_coords| self.sel = .{ .sect_start = sect_coords },
                    .sect_end => |sect_coords| self.sel = .{ .sect_end = sect_coords },
                }
            else if (input.wasJustActivated(.remove))
                switch (self.sel) {
                    .sect, .sect_start, .sect_end => |sect_coords| {
                        ctx.edit.removeSection(sect_coords.channel_index, sect_coords.section_index);
                        self.sel = .none;
                    },

                    else => {},
                };
        },

        .cursor => {
            if (input.isActive(.accept))
                switch (self.sel) {
                    .sect => |sect_coords| {
                        const sect = &ctx.edit.channels.items[sect_coords.channel_index].sections.items[sect_coords.section_index];
                        if (input.cursor_motion.x < 0) {
                            const tick_offset = @min(sect.first_tick, ticksFromWidth(input.cursor_motion.x));
                            sect.first_tick -= tick_offset;
                            sect.last_tick -= tick_offset;
                        } else {
                            const tick_offset = ticksFromWidth(input.cursor_motion.x);
                            sect.first_tick += tick_offset;
                            sect.last_tick += tick_offset;
                        }
                    },

                    .sect_start => |sect_coords| {
                        const sect = &ctx.edit.channels.items[sect_coords.channel_index].sections.items[sect_coords.section_index];
                        sect.first_tick = @min(sect.last_tick, ticksFromWidth(input.cursor_pos.x - rect.x + @as(i32, @trunc(self.scroll.x))));
                    },

                    .sect_end => |sect_coords| {
                        const sect = &ctx.edit.channels.items[sect_coords.channel_index].sections.items[sect_coords.section_index];
                        sect.last_tick = @max(sect.first_tick, ticksFromWidth(input.cursor_pos.x - rect.x + @as(i32, @trunc(self.scroll.x))));
                    },

                    else => {},
                };
        },

        .scroll => |event| {
            self.scroll.x = @max(0, self.scroll.x - event.amount.x);
            self.scroll.y = @max(0, @min(@as(f32, @floatFromInt(fullH(ctx.edit))), self.scroll.y - event.amount.y));
        },

        else => {},
    }
}

/// Called when the vertical scrollbar receives input.
fn respondVScrollbar(self: *Timeline, input: action.State, ctx: *Ctx, rect: math.Rect(i32)) !void {
    if (input.isActive(.accept))
        self.scroll.y = @floatFromInt(@divTrunc((input.cursor_pos.y - rect.y) * fullH(ctx.edit), rect.h));
}

/// Called when the horizontal scrollbar receives input.
fn respondHScrollbar(self: *Timeline, input: action.State, ctx: *Ctx, rect: math.Rect(i32)) !void {
    if (input.isActive(.accept))
        self.scroll.x = @as(f32, @floatFromInt(@divTrunc((input.cursor_pos.x - rect.x) * fullW(ctx.edit), rect.w)));
}

/// Called when the play button receives input.
fn respondPlayButton(_: *void, input: action.State, ctx: *Ctx, _: math.Rect(i32)) !void {
    if (input.wasJustActivated(.accept)) {
        ctx.is_playing = !ctx.is_playing;
        ctx.synth.seek(0);
    }
}

/// Returns the full width of a timeline displaying the given track.
fn fullW(track: Edit) i32 {
    var last_tick: u64 = 0;
    for (track.channels.items) |chan| {
        for (chan.sections.items) |sect|
            last_tick = @max(last_tick, sect.last_tick);
    }

    return @trunc(@as(f32, @floatFromInt(last_tick)) * tick_width);
}

/// Returns the full height of a timeline displaying the given track.
fn fullH(track: Edit) i32 {
    return @as(i32, @intCast(track.channels.items.len)) * channel_height;
}

/// Returns the cursor target at the given position.
fn pick(self: Timeline, track: Edit, pos: math.Vec2(i32), off: math.Vec2(i32)) Target {
    const tick = ticksFromWidth(pos.x - off.x + @as(i32, @trunc(self.scroll.x)));
    const chan_i = channelCountFromHeight(pos.y - off.y + @as(i32, @trunc(self.scroll.y)));

    if (chan_i >= track.channels.items.len)
        return .none;

    const chan = track.channels.items[chan_i];

    for (chan.sections.items, 0..) |sect, sect_i|
        if (sect.first_tick <= tick and sect.last_tick >= tick)
            return if (tick - sect.first_tick < sect_edge_width / tick_width)
                .{ .sect_start = .{ .channel_index = chan_i, .section_index = @intCast(sect_i) } }
            else if (sect.last_tick - tick < sect_edge_width / tick_width)
                .{ .sect_end = .{ .channel_index = chan_i, .section_index = @intCast(sect_i) } }
            else
                .{ .sect = .{ .channel_index = chan_i, .section_index = @intCast(sect_i) } };

    return .{ .chan = .{ .chan_i = chan_i, .tick = tick } };
}
