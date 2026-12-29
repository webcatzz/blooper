const App = @import("App.zig");
const core = @import("core");
const std = @import("std");

pub fn main(init: std.process.Init.Minimal) void {
    core.loop.run(App, init);
}

comptime {
    _ = std.testing.refAllDecls(@This());
}
