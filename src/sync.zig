//! Thread-safe data structures.

const std = @import("std");

/// A thread-safe, lock-free, SPSC queue.
pub fn SpscQueue(T: type) type {
    return struct {
        buffer: []T,
        read_index: usize = 0,
        write_index: usize = 0,

        /// Returns a new queue with the given capacity.
        ///
        /// The queue is owned by the caller and should be freed by calling `deinit`.
        pub fn initCapacity(gpa: std.mem.Allocator, capacity: usize) !@This() {
            return .{
                .buffer = try gpa.alloc(T, capacity + 1),
            };
        }

        /// Frees the queue.
        ///
        /// The queue should not be used after calling this function.
        pub fn deinit(self: *@This(), gpa: std.mem.Allocator) void {
            gpa.free(self.buffer);
        }

        /// Pushes `item` onto the queue, or returns `error.OutOfMemory` if the
        /// queue is full.
        pub fn push(self: *@This(), item: T) !void {
            const write_index = @atomicLoad(usize, &self.write_index, .monotonic);
            const next_write_index = (write_index + 1) % self.buffer.len;

            if (next_write_index == @atomicLoad(usize, &self.read_index, .acquire))
                return error.OutOfMemory;

            self.buffer[self.write_index] = item;
            @atomicStore(usize, &self.write_index, next_write_index, .release);
        }

        pub fn pop(self: *@This()) ?T {
            const read_index = @atomicLoad(usize, &self.read_index, .monotonic);

            if (read_index == @atomicLoad(usize, &self.write_index, .acquire))
                return null;

            const item = self.buffer[read_index];
            @atomicStore(usize, &self.read_index, (read_index + 1) % self.buffer.len, .release);
            return item;
        }

        /// Returns two slices containing all items in the queue. Either slice
        /// may be empty.
        ///
        /// This function is not thread-safe.
        pub fn slices(self: @This()) [2][]T {
            return if (self.read_index <= self.write_index) .{
                self.buffer[self.read_index..self.write_index],
                &.{},
            } else .{
                self.buffer[self.read_index..self.buffer.len],
                self.buffer[0..self.write_index],
            };
        }
    };
}
