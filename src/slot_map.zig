const std = @import("std");

/// An unsigned integer type used to index into slot maps.
const Index = u16;
/// An unsigned integer type used to represent a generation.
const GenerationIndex = u16;

/// A stable, versioned key for an item in a slot map.
pub const Id = packed struct {
    /// An index into the slot map's buffer.
    index: Index,
    /// The generation counter. Should be odd, and should match the generation
    /// of the ID's corresponding slot.
    gen: GenerationIndex,
};

/// The same allocator should be used throughout the map's lifetime.
pub fn SlotMap(T: type) type {
    return struct {
        slots: []Slot,

        /// A slot map containing no items.
        pub const empty: @This() = .{ .slots = &.{} };

        pub const Slot = struct {
            /// `undefined` for even `gen`.
            value: T = undefined,
            /// The generation counter. Even generations are unoccupied, odd
            /// generations contain a value.
            gen: GenerationIndex = 0,

            /// Returns the state of the slot.
            pub fn state(self: Slot) enum { free, occupied, exhausted } {
                return if (self.gen >= std.math.maxInt(GenerationIndex) - 1)
                    .exhausted
                else if (self.gen % 2 == 1)
                    .occupied
                else
                    .free;
            }
        };

        /// Frees the map.
        ///
        /// The map should not be used after calling this function.
        pub fn deinit(self: *@This(), gpa: std.mem.Allocator) void {
            gpa.free(self.slots);
            self.* = undefined;
        }

        /// Marks a free slot as occupied and returns its ID.
        ///
        /// Allocates additional memory if no slots are free.
        pub fn reserve(self: *@This(), gpa: std.mem.Allocator) !Id {
            return self.reserveBounded() catch {
                @branchHint(.unlikely);

                const index = self.slots.len;

                self.slots = try gpa.realloc(self.slots, std.ArrayList(Slot).growCapacity(index + 1));
                @memset(self.slots[index..], .{ .gen = 0 });

                self.slots[index].gen = 1;
                return .{ .index = @intCast(index), .gen = 1 };
            };
        }

        /// Marks a free slot as occupied and returns its ID.
        ///
        /// Returns `error.OutOfMemory` if no slots are free.
        pub fn reserveBounded(self: *@This()) !Id {
            for (self.slots[0..@min(self.slots.len, std.math.maxInt(Index))], 0..) |*slot, i|
                if (slot.state() == .free) {
                    slot.gen += 1;
                    return .{ .index = @intCast(i), .gen = slot.gen };
                };
            return error.OutOfMemory;
        }

        /// Marks a free slot as occupied and returns its ID.
        ///
        /// Asserts that the map has capacity for one additional free.
        pub fn reserveAssumeCapacity(self: *@This()) !Id {
            return self.reserveBounded() catch unreachable;
        }

        /// Inserts the given item and returns its ID.
        ///
        /// Allocates additional memory if necessary.
        pub fn insert(self: *@This(), gpa: std.mem.Allocator, item: T) !Id {
            const id = try self.reserve(gpa);
            self.slots[id.index].value = item;
            return id;
        }

        /// Inserts the given item and returns its ID.
        ///
        /// Returns `error.OutOfMemory` if all slots are exhausted.
        pub fn insertBounded(self: *@This(), item: T) !Id {
            const id = try self.reserveBounded();
            self.slots[id.index].value = item;
            return id;
        }

        /// Inserts the given item and returns its ID.
        ///
        /// Asserts that the map has capacity for one additional item.
        pub fn insertAssumeCapacity(self: *@This(), item: T) !Id {
            const id = try self.reserveAssumeCapacity();
            self.slots[id.index].value = item;
            return id;
        }

        /// Removes the item with the given ID and returns it.
        ///
        /// Asserts that the ID is valid.
        pub fn remove(self: *@This(), id: Id) T {
            const slot = &self.slots[id.index];
            std.debug.assert(slot.state() == .occupied);
            std.debug.assert(id.gen == slot.gen);
            slot.gen += 1;
            return slot.value;
        }

        /// Returns the item with the given ID.
        ///
        /// Asserts that the ID is valid.
        pub fn get(self: @This(), id: Id) T {
            const slot = self.slots[id.index];
            std.debug.assert(slot.state() == .occupied);
            std.debug.assert(id.gen == slot.gen);
            return slot.value;
        }

        /// Returns a pointer to the item with the given ID.
        ///
        /// Asserts that the ID is valid.
        pub fn ptr(self: *@This(), id: Id) *T {
            const slot = &self.slots[id.index];
            std.debug.assert(slot.state() == .occupied);
            std.debug.assert(id.gen == slot.gen);
            return &slot.value;
        }

        /// Returns a constant pointer to the item with the given ID.
        ///
        /// Asserts that the ID is valid.
        pub fn constPtr(self: @This(), id: Id) *const T {
            const slot = &self.slots[id.index];
            std.debug.assert(slot.state() == .occupied);
            std.debug.assert(id.gen == slot.gen);
            return &slot.value;
        }

        /// Returns the number of items in the map.
        pub fn count(self: @This()) Index {
            var total: Index = 0;
            for (self.slots) |slot|
                if (slot.state() == .occupied) {
                    total += 1;
                };
            return total;
        }

        /// Returns an iterator over pointers to items in the slot map.
        pub fn ptrIterator(self: *@This()) struct {
            slot_map: *SlotMap(T),
            index: usize = 0,

            /// Returns the next item in the map, or `null`.
            pub fn next(iter: *@This()) ?*T {
                while (iter.index < iter.slot_map.slots.len) {
                    const slot = &iter.slot_map.slots[iter.index];
                    iter.index += 1;

                    if (slot.state() == .occupied)
                        return &slot.value;
                }
                return null;
            }
        } {
            return .{ .slot_map = self };
        }
    };
}
