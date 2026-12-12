//! Data structures for representing user input.

const math = @import("math");

const input = @This();

pub const Event = union(Type) {
    button: Event.Button,
    cursor: Event.Cursor,
    scroll: Event.Scroll,
    char: Event.Char,

    /// A button is pressed or released.
    pub const Button = struct { button: input.Button, is_pressed: bool };
    /// A cursor is moved to a new position.
    pub const Cursor = struct { pos: math.Vec2(i32) };
    /// A wheel or trackpad is scrolled by some amount.
    pub const Scroll = struct { amount: math.Vec2(f32) };
    /// A UTF-32 character is input.
    pub const Char = struct { char: u32 };

    /// The type of an input event.
    pub const Type = enum {
        button,
        cursor,
        scroll,
        char,
    };

    /// Returns an event of the given type.
    pub fn of(comptime t: Type) type {
        return switch (t) {
            .button => Event.Button,
            .cursor => Event.Cursor,
            .scroll => Event.Scroll,
            .char => Event.Char,
        };
    }
};

/// A button the user might press.
///
/// The order of fields is significant; they are enumerated in the same order as
/// their Sokol counterparts so that converting from one to the other can be
/// optimized.
pub const Button = enum(u8) {
    key_space,
    key_apostrophe,
    key_comma,
    key_minus,
    key_period,
    key_slash,
    key_0,
    key_1,
    key_2,
    key_3,
    key_4,
    key_5,
    key_6,
    key_7,
    key_8,
    key_9,
    key_semicolon,
    key_equals,
    key_a,
    key_b,
    key_c,
    key_d,
    key_e,
    key_f,
    key_g,
    key_h,
    key_i,
    key_j,
    key_k,
    key_l,
    key_m,
    key_n,
    key_o,
    key_p,
    key_q,
    key_r,
    key_s,
    key_t,
    key_u,
    key_v,
    key_w,
    key_x,
    key_y,
    key_z,
    key_lbracket,
    key_backslash,
    key_rbracket,
    key_grave,
    key_world_1,
    key_world_2,
    key_escape,
    key_enter,
    key_tab,
    key_backspace,
    key_insert,
    key_delete,
    key_right,
    key_left,
    key_down,
    key_up,
    key_page_up,
    key_page_down,
    key_home,
    key_end,
    key_caps_lock,
    key_scroll_lock,
    key_num_lock,
    key_print_screen,
    key_pause,
    key_f1,
    key_f2,
    key_f3,
    key_f4,
    key_f5,
    key_f6,
    key_f7,
    key_f8,
    key_f9,
    key_f10,
    key_f11,
    key_f12,
    key_f13,
    key_f14,
    key_f15,
    key_f16,
    key_f17,
    key_f18,
    key_f19,
    key_f20,
    key_f21,
    key_f22,
    key_f23,
    key_f24,
    key_f25,
    key_pad_0,
    key_pad_1,
    key_pad_2,
    key_pad_3,
    key_pad_4,
    key_pad_5,
    key_pad_6,
    key_pad_7,
    key_pad_8,
    key_pad_9,
    key_pad_decimal,
    key_pad_div,
    key_pad_mul,
    key_pad_sub,
    key_pad_add,
    key_pad_enter,
    key_pad_equals,
    key_lshift,
    key_lctrl,
    key_lalt,
    key_lsuper,
    key_rshift,
    key_rctrl,
    key_ralt,
    key_rsuper,
    key_menu,

    mouse_left,
    mouse_right,
    mouse_middle,
};
