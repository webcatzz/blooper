//! Common math types.

/// A 2D vector with components of type `T`.
pub fn Vec2(T: type) type {
    return struct {
        x: T = 0,
        y: T = 0,

        /// A vector with all components set to `0`.
        pub const zero: Vec2(T) = .{ .x = 0, .y = 0 };
        /// A vector with all components set to `1`.
        pub const one: Vec2(T) = .{ .x = 1, .y = 1 };
        /// A unit vector facing left.
        pub const left: Vec2(T) = .{ .x = -1 };
        /// A unit vector facing right.
        pub const right: Vec2(T) = .{ .x = 1 };
        /// A unit vector facing up.
        pub const up: Vec2(T) = .{ .y = -1 };
        /// A unit vector facing down.
        pub const down: Vec2(T) = .{ .y = 1 };

        /// Returns a vector with all components set to `v`.
        pub fn all(v: T) Vec2(T) {
            return .{ .x = v, .y = v };
        }

        // Arithmetic

        /// Adds the given vectors, component-wise.
        pub fn add(self: Vec2(T), other: Vec2(T)) Vec2(T) {
            return .{ .x = self.x + other.x, .y = self.y + other.y };
        }

        /// Subtracts `other` from `self`, component-wise.
        pub fn sub(self: Vec2(T), other: Vec2(T)) Vec2(T) {
            return .{ .x = self.x - other.x, .y = self.y - other.y };
        }

        /// Multiplies the given vectors, component-wise.
        pub fn mul(self: Vec2(T), other: Vec2(T)) Vec2(T) {
            return .{ .x = self.x * other.x, .y = self.y * other.y };
        }

        /// Divides `self` by `other`, component-wise.
        pub fn div(self: Vec2(T), other: Vec2(T)) Vec2(T) {
            return .{ .x = self.x / other.x, .y = self.y / other.y };
        }

        /// Divides `self` by `other`, component-wise. Rounds toward zero.
        pub fn divTrunc(self: Vec2(T), other: Vec2(T)) Vec2(T) {
            return .{ .x = @divTrunc(self.x, other.x), .y = @divTrunc(self.y, other.y) };
        }

        /// Adds the given vectors in place, component-wise.
        pub fn addAssign(self: *Vec2(T), other: Vec2(T)) void {
            self.x += other.x;
            self.y += other.y;
        }

        /// Subtracts `other` from `self` in place, component-wise.
        pub fn subAssign(self: *Vec2(T), other: Vec2(T)) void {
            self.x -= other.x;
            self.y -= other.y;
        }

        /// Multiplies the given vectors in place, component-wise.
        pub fn mulAssign(self: *Vec2(T), other: Vec2(T)) void {
            self.x *= other.x;
            self.y *= other.y;
        }

        /// Divides `self` by `other` in place, component-wise.
        pub fn divAssign(self: *Vec2(T), other: Vec2(T)) void {
            self.x /= other.x;
            self.y /= other.y;
        }

        // Casting

        /// Coerces the components of the vector to the given type.
        pub fn coerce(self: Vec2(T), U: type) Vec2(U) {
            return .{ .x = self.x, .y = self.y };
        }

        /// Invokes `@trunc` on the components of the vector.
        pub fn trunc(self: Vec2(T), U: type) Vec2(U) {
            return .{ .x = @trunc(self.x), .y = @trunc(self.y) };
        }

        pub fn withZ(self: Vec2(T), z: T) Vec3(T) {
            return .{ .x = self.x, .y = self.y, .z = z };
        }
    };
}

/// A 3D vector with components of type `T`.
pub fn Vec3(T: type) type {
    return struct {
        x: T = 0,
        y: T = 0,
        z: T = 0,

        /// A vector with all components set to `0`.
        pub const zero: Vec3(T) = .{ .x = 0, .y = 0, .z = 0 };
        /// A vector with all components set to `1`.
        pub const one: Vec3(T) = .{ .x = 1, .y = 1, .z = 1 };
        /// A unit vector facing left.
        pub const left: Vec3(T) = .{ .x = -1 };
        /// A unit vector facing right.
        pub const right: Vec3(T) = .{ .x = 1 };
        /// A unit vector facing up.
        pub const up: Vec3(T) = .{ .y = -1 };
        /// A unit vector facing down.
        pub const down: Vec3(T) = .{ .y = 1 };
        /// A unit vector facing the background.
        pub const back: Vec3(T) = .{ .z = -1 };
        /// A unit vector facing the foreground.
        pub const fore: Vec3(T) = .{ .z = 1 };

        /// Returns a vector with all components set to `v`.
        pub fn all(v: T) Vec3(T) {
            return .{ .x = v, .y = v };
        }

        pub fn xy(self: Vec3(T)) Vec2(T) {
            return .{ .x = self.x, .y = self.y };
        }

        /// Adds the given vectors, component-wise.
        pub fn add(self: Vec3(T), other: Vec3(T)) Vec3(T) {
            return .{ .x = self.x + other.x, .y = self.y + other.y, .z = self.z + other.z };
        }

        /// Subtracts `other` from `self`, component-wise.
        pub fn sub(self: Vec3(T), other: Vec3(T)) Vec3(T) {
            return .{ .x = self.x - other.x, .y = self.y - other.y, .z = self.z - other.z };
        }

        /// Multiplies the given vectors, component-wise.
        pub fn mul(self: Vec3(T), other: anytype) Vec3(T) {
            return if (@TypeOf(other) == Vec3(T))
                .{ .x = self.x * other.x, .y = self.y * other.y, .z = self.z * other.z }
            else if (@TypeOf(other) == T)
                .{ .x = self.x * other, .y = self.y * other, .z = self.z * other }
            else
                @compileError("`Vec3(T).mul` should only be called with an argument of type `Vec3(T)` or `T`");
        }

        /// Divides `self` by `other`, component-wise.
        pub fn div(self: Vec3(T), other: anytype) Vec3(T) {
            return if (@TypeOf(other) == Vec3(T))
                .{ .x = self.x / other.x, .y = self.y / other.y, .z = self.z / other.z }
            else if (@TypeOf(other) == T)
                .{ .x = self.x / other, .y = self.y / other, .z = self.z / other }
            else
                @compileError("`Vec3(T).div` should only be called with an argument of type `Vec3(T)` or `T`");
        }

        /// Returns the dot product of `self` and `other`.
        pub fn dot(self: Vec3(T), other: Vec3(T)) T {
            return self.x * other.x + self.y * other.y + self.z * other.z;
        }

        /// Returns the cross product of `self` and `other`.
        pub fn cross(self: Vec3(T), other: Vec3(T)) Vec3(T) {
            return .{
                .x = self.y * other.z - self.z * other.y,
                .y = self.z * other.x - self.x * other.z,
                .z = self.x * other.y - self.y - other.x,
            };
        }

        pub fn len(self: Vec3(T)) f32 {
            return @sqrt(self.x * self.x + self.y * self.y + self.z * self.z);
        }

        pub fn normalize(self: Vec3(T)) Vec3(T) {
            return self.div(self.len());
        }
    };
}

/// A 2D axis-aligned rectangle with coordinates of type `T`.
pub fn Rect(T: type) type {
    return struct {
        x: T = 0,
        y: T = 0,
        w: T,
        h: T,

        /// A rectangle with zero size and its top-left corner at the origin.
        pub const zero: Rect(T) = .{ .w = 0, .h = 0 };

        /// Returns the x-position of the bottom-right corner of the rectangle.
        pub fn x2(self: Rect(T)) T {
            return self.x + self.w;
        }

        /// Returns the y-position of the bottom-right corner of the rectangle.
        pub fn y2(self: Rect(T)) T {
            return self.y + self.h;
        }

        /// Returns the position of the to-left corner of the rectangle.
        pub fn offset(self: Rect(T)) Vec2(T) {
            return .{ .x = self.x, .y = self.y };
        }

        /// Returns the size of the rectangle.
        pub fn size(self: Rect(T)) Vec2(T) {
            return .{ .x = self.w, .y = self.h };
        }

        /// Returns `true` if the rectangle contains `point`.
        pub fn contains(self: Rect(T), point: Vec2(T)) bool {
            return point.x >= self.x and point.x <= self.x2() and
                point.y >= self.y and point.y <= self.y2();
        }

        /// Returns the intersection of the given rectangles.
        pub fn intersect(self: Rect(T), other: Rect(T)) Rect(T) {
            const x = @max(self.x, other.x);
            const y = @max(self.y, other.y);
            return .{
                .x = x,
                .y = y,
                .w = @min(self.x + self.w, other.x + other.w) - x,
                .h = @min(self.y + self.h, other.y + other.h) - y,
            };
        }

        // Sizing

        /// Returns the rectangle with `side` expanded by `amount`.
        pub fn growSide(self: Rect(T), comptime side: Side, amount: T) Rect(T) {
            return switch (side) {
                .left => .{ .x = self.x - amount, .y = self.y, .w = self.w + amount, .h = self.h },
                .right => .{ .x = self.x, .y = self.y, .w = self.w + amount, .h = self.h },
                .top => .{ .x = self.x, .y = self.y - amount, .w = self.w, .h = self.h + amount },
                .bottom => .{ .x = self.x, .y = self.y, .w = self.w, .h = self.h + amount },
            };
        }

        /// Returns the rectangle with `side` shrunk by `amount`.
        pub fn shrinkSide(self: Rect(T), comptime side: Side, amount: T) Rect(T) {
            return switch (side) {
                .left => .{ .x = self.x + amount, .y = self.y, .w = self.w - amount, .h = self.h },
                .right => .{ .x = self.x, .y = self.y, .w = self.w - amount, .h = self.h },
                .top => .{ .x = self.x, .y = self.y + amount, .w = self.w, .h = self.h - amount },
                .bottom => .{ .x = self.x, .y = self.y, .w = self.w, .h = self.h - amount },
            };
        }

        /// Returns the rectangle with its sides expanded by the given offsets.
        pub fn grow(self: Rect(T), amount: Sides(T)) Rect(T) {
            return .{
                .x = self.x - amount.left,
                .y = self.y - amount.top,
                .w = self.w + amount.left + amount.right,
                .h = self.h + amount.top + amount.bottom,
            };
        }

        /// Returns the rectangle with its sides shrunk by the given offsets.
        pub fn shrink(self: Rect(T), amount: Sides(T)) Rect(T) {
            return .{
                .x = self.x + amount.left,
                .y = self.y + amount.top,
                .w = self.w - amount.left - amount.right,
                .h = self.h - amount.top - amount.bottom,
            };
        }

        /// Splits the rectangle into two at `point` along `axis`.
        pub fn split(self: Rect(T), comptime axis: Axis, point: T) struct { Rect(T), Rect(T) } {
            return switch (axis) {
                .x => .{
                    .{ .x = self.x, .y = self.y, .w = point, .h = self.h },
                    .{ .x = self.x + point, .y = self.y, .w = self.w - point, .h = self.h },
                },
                .y => .{
                    .{ .x = self.x, .y = self.y, .w = self.w, .h = point },
                    .{ .x = self.x, .y = self.y + point, .w = self.w, .h = self.h - point },
                },
            };
        }
    };
}

/// A 3D axis-aligned box with coordinates of type `T`.
pub fn Box(T: type) type {
    return struct {
        x: T = 0,
        y: T = 0,
        z: T = 0,
        w: T,
        h: T,
        d: T,

        /// A box with zero size and its top-left corner at the origin.
        pub const zero: Box(T) = .{ .w = 0, .h = 0, .d = 0 };

        pub fn cube(v: T) Box(T) {
            return .{ .w = v, .h = v, .d = v };
        }

        pub fn x2(self: Box(T)) T {
            return self.x + self.w;
        }

        pub fn y2(self: Box(T)) T {
            return self.y + self.h;
        }

        pub fn z2(self: Box(T)) T {
            return self.z + self.d;
        }

        /// Returns `true` if the given boxes intersect.
        pub fn intersects(self: Box(T), other: Box(T)) bool {
            return self.x <= other.x2() and
                self.x2() >= other.x and
                self.y <= other.y2() and
                self.y2() >= other.y;
        }
    };
}

/// Stores an offset for each cardinal side.
pub fn Sides(T: type) type {
    return struct {
        left: T = 0,
        right: T = 0,
        top: T = 0,
        bottom: T = 0,

        /// Returns a value with all offsets set to `v`.
        pub fn all(v: T) Sides(T) {
            return .{ .left = v, .right = v, .top = v, .bottom = v };
        }
    };
}

/// An RGBA color.
pub fn Color(T: type) type {
    const max_v: f32 =
        if (@typeInfo(T) == .float)
            1
        else if (T == u8)
            255
        else
            @compileError("`Color` component type should be `u8` or a floating-point type");

    return struct {
        r: T,
        g: T,
        b: T,
        a: T,

        /// A color with all components set to `0`.
        pub const zero: Color(T) = .{ .r = 0, .g = 0, .b = 0, .a = 0 };
        /// Absolute black.
        pub const black: Color(T) = .{ .r = 0, .g = 0, .b = 0, .a = max_v };
        /// Absolute white.
        pub const white: Color(T) = .{ .r = max_v, .g = max_v, .b = max_v, .a = max_v };
        /// Absolute red.
        pub const red: Color(T) = .{ .r = max_v, .g = 0, .b = 0, .a = max_v };
        /// Absolute green.
        pub const green: Color(T) = .{ .r = 0, .g = max_v, .b = 0, .a = max_v };
        /// Absolute blue.
        pub const blue: Color(T) = .{ .r = 0, .g = 0, .b = max_v, .a = max_v };
        /// Absolute cyan.
        pub const cyan: Color(T) = .{ .r = 0, .g = max_v, .b = max_v, .a = max_v };
        /// Absolute magenta.
        pub const magenta: Color(T) = .{ .r = max_v, .g = 0, .b = max_v, .a = max_v };
        /// Absolute yellow.
        pub const yellow: Color(T) = .{ .r = max_v, .g = max_v, .b = 0, .a = max_v };
    };
}

pub const Axis = enum { x, y };

pub const Side = enum {
    left,
    right,
    top,
    bottom,

    /// Returns a unit vector oriented toward the given side.
    pub fn vector(self: Side, T: type) Vec2(T) {
        return switch (self) {
            .left => .left,
            .right => .right,
            .top => .up,
            .bottom => .down,
        };
    }
};
