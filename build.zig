const imgui = @import("imgui");
const sokol = @import("sokol");
const std = @import("std");

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // Options

    const dev = b.option(bool, "dev", "Compile with development tools") orelse (optimize == .debug);
    const use_tracy = b.option(bool, "tracy", "Compile with the Tracy profiler") orelse false;

    const opts = b.addOptions();
    opts.addOption(bool, "dev", dev);
    opts.addOption(bool, "use_tracy", use_tracy);

    const opts_mod = opts.createModule();

    // Dependencies

    const ztracy = b.dependency("ztracy", .{
        .enable_ztracy = use_tracy,
        .callstack = 64,
    });

    const ztracy_mod = ztracy.module("root");
    const ztracy_art = ztracy.artifact("tracy");

    const imgui_dep = b.dependency("imgui", .{});
    const imgui_cfg = imgui.getConfig(false);
    const imgui_mod = imgui_dep.module(imgui_cfg.module_name);

    const sokol_dep = b.dependency("sokol", .{
        .with_sokol_imgui = dev,
        .with_tracing = dev,
    });

    sokol_dep.artifact("sokol_clib").root_module.addIncludePath(imgui_dep.path(imgui_cfg.include_dir));

    const sokol_mod = sokol_dep.module("sokol");

    // Utility modules

    const ase_mod = b.createModule(.{
        .root_source_file = b.path("src/ase.zig"),
    });

    const math_mod = b.createModule(.{
        .root_source_file = b.path("src/math.zig"),
    });

    const slot_map_mod = b.createModule(.{
        .root_source_file = b.path("src/slot_map.zig"),
    });

    const sync_mod = b.createModule(.{
        .root_source_file = b.path("src/sync.zig"),
    });

    // Synth module

    const synth_mod = b.addModule("synth", .{
        .root_source_file = b.path("src/synth/Synth.zig"),
        .target = target,
        .optimize = optimize,
    });

    // Asset modules

    const shd_mod = try sokol.shdc.createModule(b, "shader", sokol_mod, .{
        .shdc_dep = sokol_dep.builder.dependency("shdc", .{}),
        .input = "res/shd/basic.glsl",
        .output = "res/shd/basic.zig",
        .slang = .{
            .glsl410 = true,
            .glsl300es = true,
            .hlsl4 = true,
            .metal_macos = true,
            .wgsl = true,
        },
    });

    const spr_art = b.addRunArtifact(b.addExecutable(.{
        .name = "spr",
        .root_module = b.createModule(.{
            .root_source_file = b.path("build/spr.zig"),
            .target = target,
            .optimize = .debug,
            .imports = &.{
                .{ .name = "ase", .module = ase_mod },
            },
        }),
    }));

    const spr_path = spr_art.addOutputFileArg2("res/spr.zon", .{});
    spr_art.addFileArg2(b.path("res/spr.aseprite"), .{});

    const spr_mod = b.createModule(.{
        .root_source_file = spr_path,
    });

    // Core module

    const core_mod = b.createModule(.{
        .root_source_file = b.path("src/core/root.zig"),
        .imports = &.{
            .{ .name = "ase", .module = ase_mod },
            .{ .name = "imgui", .module = imgui_mod },
            .{ .name = "math", .module = math_mod },
            .{ .name = "opts", .module = opts_mod },
            .{ .name = "shd", .module = shd_mod },
            .{ .name = "sokol", .module = sokol_mod },
            .{ .name = "spr", .module = spr_mod },
            .{ .name = "ztracy", .module = ztracy_mod },
        },
    });

    core_mod.linkLibrary(ztracy_art);

    // App module

    const app_mod = b.createModule(.{
        .root_source_file = b.path("src/app/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "core", .module = core_mod },
            .{ .name = "math", .module = math_mod },
            .{ .name = "opts", .module = opts_mod },
            .{ .name = "slot_map", .module = slot_map_mod },
            .{ .name = "sync", .module = sync_mod },
            .{ .name = "Synth", .module = synth_mod },
        },

        .strip = if (use_tracy) false else null,
    });

    if (dev) {
        app_mod.addImport("sokol", sokol_mod);
        app_mod.addImport("imgui", imgui_mod);
    }

    // App executable

    const app_exe = b.addExecutable(.{
        .name = "blooper",
        .root_module = app_mod,
    });

    b.installArtifact(app_exe);
    b.installFile("res/spr.aseprite", "res/spr.aseprite");

    const app_cmd = b.addRunArtifact(app_exe);
    app_cmd.step.dependOn(b.getInstallStep());

    const app_test_exe = b.addTest(.{ .root_module = app_mod });
    const app_test_cmd = b.addRunArtifact(app_test_exe);

    const bundle_dsym = b.addSystemCommand(&.{ "dsymutil", "zig-out/bin/blooper" });
    bundle_dsym.step.dependOn(b.getInstallStep());
    const app_profile_cmd = b.addSystemCommand(&.{ "sudo", "zig-out/bin/blooper" });
    app_profile_cmd.step.dependOn(&bundle_dsym.step);

    // Steps

    const run_step = b.step("run", "Run the app");
    run_step.dependOn(&app_cmd.step);

    const profile_step = b.step("profile", "Profile the app");
    profile_step.dependOn(&app_profile_cmd.step);

    const test_step = b.step("test", "Run unit tests");
    test_step.dependOn(&app_test_cmd.step);

    const ck_step = b.step("check", "Analyze code without compiling");
    ck_step.dependOn(&app_exe.step);
}
