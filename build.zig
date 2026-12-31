const std = @import("std");

// Although this function looks imperative, note that its job is to
// declaratively construct a build graph that will be executed by an external
// runner.
pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // These options will receive values from the parent build
    const static_mode = b.option(bool, "static", "Enable static mode") orelse false;
    const enable_atomic = b.option(bool, "atomic", "Enable atomic operations") orelse true;

    // Create build_options module
    const build_options = b.addOptions();
    build_options.addOption(bool, "static_mode", static_mode);
    build_options.addOption(bool, "enable_atomic", enable_atomic); // 2. Create a module from the user's file path only if provided

    var vapor_imports = std.array_list.Managed(std.Build.Module.Import).init(b.allocator);
    const build_options_module = build_options.createModule();
    vapor_imports.append(.{ .name = "build_options", .module = build_options_module }) catch @panic("OOM");

    const vapor_module = b.addModule("vapor", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = vapor_imports.items,
    });

    // KeyStone, sign-in against a KeyStone backend, is a module of its own so
    // apps that do not authenticate never see it. Apps that do add it as the
    // import "keystone":
    //
    //   exe.root_module.addImport("keystone", vapor_dep.module("keystone"));
    _ = b.addModule("keystone", .{
        .root_source_file = b.path("keystone/KeyStone.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "vapor", .module = vapor_module }},
    });

    // Runs an app in a Mac window instead of a browser (native/macos.zig).
    // Apps get it through `addMacApp` below.
    if (target.result.os.tag == .macos) {
        const macos_module = b.addModule("vapor-macos", .{
            .root_source_file = b.path("native/macos.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{.{ .name = "vapor", .module = vapor_module }},
        });
        macos_module.linkFramework("AppKit", .{});
        macos_module.linkFramework("CoreText", .{});
    }

    // The JS runtime the wasm talks to. It ships prebuilt in js/dist so apps
    // need no Node toolchain, and it travels with the Zig source so the two
    // can never come from different versions. Apps install it with:
    //
    //   b.getInstallStep().dependOn(&b.addInstallBinFile(
    //       vapor_dep.namedLazyPath("runtime"), "bundle.min.js").step);
    b.addNamedLazyPath("runtime", b.path("js/dist/bundle.min.js"));
    // Optional browser-API bindings (audio, canvas, geolocation, ...). The core
    // runtime loads it from beside itself only when an app's wasm needs it, so
    // install it next to bundle.min.js:
    //
    //   b.getInstallStep().dependOn(&b.addInstallBinFile(
    //       vapor_dep.namedLazyPath("runtime-browser"), "browser.min.js").step);
    b.addNamedLazyPath("runtime-browser", b.path("js/dist/browser.min.js"));

    // Maintainers only: regenerate js/dist/bundle.min.js after editing js/src.
    // The esbuild version is pinned so the committed bundle is reproducible.
    const runtime_step = b.step("runtime", "Rebuild js/dist/bundle.min.js from js/src (needs npx)");
    const bundles = [_][2][]const u8{
        .{ "js/src/main.js", "js/dist/bundle.min.js" },
        .{ "js/src/browser/index.js", "js/dist/browser.min.js" },
    };
    for (bundles) |bundle| {
        const esbuild = b.addSystemCommand(&.{
            "npx",                                "--yes",
            "esbuild@0.28.0",                     bundle[0],
            "--bundle",                           "--minify",
            "--format=esm",                       "--log-level=warning",
            b.fmt("--outfile={s}", .{bundle[1]}),
        });
        esbuild.setCwd(b.path("."));
        runtime_step.dependOn(&esbuild.step);
    }

    const test_config_module = b.createModule(.{
        .root_source_file = b.path("tests/support/config.zig"),
        .target = target,
        .optimize = optimize,
    });

    const test_vapor_module = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "build_options", .module = build_options_module },
        },
        .link_libc = true,
    });

    const test_theme_module = b.createModule(.{
        .root_source_file = b.path("tests/support/theme.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "vapor", .module = test_vapor_module },
        },
    });

    test_vapor_module.addImport("config", test_config_module);
    test_vapor_module.addImport("theme", test_theme_module);

    const test_keystone_module = b.createModule(.{
        .root_source_file = b.path("keystone/KeyStone.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "vapor", .module = test_vapor_module }},
    });

    const tests_mod = b.createModule(.{
        .root_source_file = b.path("tests/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "vapor", .module = test_vapor_module },
            .{ .name = "keystone", .module = test_keystone_module },
            .{ .name = "config", .module = test_config_module },
            .{ .name = "theme", .module = test_theme_module },
        },
        .link_libc = true,
    });

    const unit_tests = b.addTest(.{ .name = "vapor-tests", .root_module = tests_mod });
    const run_unit_tests = b.addRunArtifact(unit_tests);

    const string_table_tests = b.addTest(.{
        .name = "string-table-tests",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/lib/string_table.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    const run_string_table_tests = b.addRunArtifact(string_table_tests);

    const pool_tests = b.addTest(.{
        .name = "pool-tests",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/lib/Pool.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    const run_pool_tests = b.addRunArtifact(pool_tests);

    const keystone_tests = b.addTest(.{ .name = "keystone-tests", .root_module = test_keystone_module });
    const run_keystone_tests = b.addRunArtifact(keystone_tests);

    // Test blocks inside src/lib: see the `test` block in src/root.zig.
    const lib_tests = b.addTest(.{ .name = "vapor-lib-tests", .root_module = test_vapor_module });
    const run_lib_tests = b.addRunArtifact(lib_tests);

    const test_step = b.step("test", "Run Vapor unit tests");
    test_step.dependOn(&run_lib_tests.step);
    test_step.dependOn(&run_unit_tests.step);
    test_step.dependOn(&run_keystone_tests.step);
    test_step.dependOn(&run_string_table_tests.step);
    test_step.dependOn(&run_pool_tests.step);

    // These parts of the native host depend on nothing, so are tested everywhere;
    // the AppKit host opens a window, so only on a Mac. With an explicit
    // -Dtarget Zig does not look for the SDK, so AppKit would not be found.
    for ([_][]const u8{ "layout", "icons", "svg", "origin" }) |name| {
        const pure_tests = b.addTest(.{
            .name = b.fmt("native-{s}-tests", .{name}),
            .root_module = b.createModule(.{ .root_source_file = b.path(b.fmt("native/{s}.zig", .{name})), .target = target, .optimize = optimize }),
        });
        test_step.dependOn(&b.addRunArtifact(pure_tests).step);
    }
    if (target.result.os.tag == .macos and target.query.isNativeOs()) addMacos(b, target, optimize, build_options_module, test_step);

    // Every extern fn must exist in the shipped runtime, or the browser refuses
    // to load any app that reaches it. See tools/check_abi.zig.
    const abi_tool_mod = b.createModule(.{
        .root_source_file = b.path("tools/check_abi.zig"),
        .target = b.graph.host,
        .optimize = .debug,
    });
    const abi_tool = b.addExecutable(.{ .name = "check-abi", .root_module = abi_tool_mod });
    const run_abi = b.addRunArtifact(abi_tool);
    run_abi.setCwd(b.path("."));
    run_abi.addArgs(&.{ "src", "js/dist/bundle.min.js", "js/dist/browser.min.js" });
    run_abi.addFileInput(b.path("js/dist/bundle.min.js"));
    run_abi.addFileInput(b.path("js/dist/browser.min.js"));
    run_abi.has_side_effects = true;
    const abi_step = b.step("check-abi", "Verify the JS runtime implements every wasm import");
    abi_step.dependOn(&run_abi.step);
    test_step.dependOn(&run_abi.step);
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = abi_tool_mod })).step);

    // Rewrites an app's source for renamed and removed APIs:
    //   zig build migrate -- ../my-app/src            (lists the changes)
    //   zig build migrate -- ../my-app/src --write    (applies them)
    // See tools/migrate.zig.
    const migrate_mod = b.createModule(.{
        .root_source_file = b.path("tools/migrate.zig"),
        .target = b.graph.host,
        .optimize = .debug,
    });
    const migrate_tool = b.addExecutable(.{ .name = "vapor-migrate", .root_module = migrate_mod });
    const run_migrate = b.addRunArtifact(migrate_tool);
    run_migrate.addPassthruArgs();
    run_migrate.has_side_effects = true;
    const migrate_step = b.step("migrate", "Rewrite an app's source for renamed vapor APIs (zig build migrate -- <dir> [--write])");
    migrate_step.dependOn(&run_migrate.step);
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = migrate_mod })).step);

    // Hashes a release's files and points its pages at them; apps run it
    // through `addRelease` below. See tools/release.zig.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("tools/release.zig"),
        .target = b.graph.host,
        .optimize = .debug,
    }) })).step);

    // End-to-end tests in headless Chrome: builds tests/browser/app against
    // this checkout, then drives it (tests/browser/run.mjs). Needs Node >= 22
    // and Chrome, so it is its own step rather than part of `test`.
    const browser_step = b.step("browser-test", "Run the browser tests (needs Node >= 22 and Chrome)");
    const browser_optimize = b.option(
        std.lang.Optimize,
        "browser-optimize",
        "Optimize mode for the browser-test app (default debug; CI also runs small, what apps ship)",
    ) orelse .debug;
    const browser_static = b.option(
        bool,
        "browser-static",
        "Run the browser tests against prerendered pages (-Dgenerate), i.e. the hydration path",
    ) orelse false;
    const browser_dev = b.option(bool, "browser-dev", "Build the browser-test app with -Ddev (Zig's own wasm backend)") orelse false;
    const build_app = b.addSystemCommand(&.{
        b.graph.zig_exe,
        "build",
        b.fmt("-Doptimize={s}", .{@tagName(browser_optimize)}),
        b.fmt("-Dgenerate={}", .{browser_static}),
        b.fmt("-Ddev={}", .{browser_dev}),
    });
    build_app.setCwd(b.path("tests/browser/app"));
    build_app.has_side_effects = true;
    const run_browser = b.addSystemCommand(&.{ "node", "tests/browser/run.mjs" });
    if (browser_static) run_browser.addArg("--static");
    run_browser.setCwd(b.path("."));
    run_browser.has_side_effects = true;
    run_browser.step.dependOn(&build_app.step);
    const build_bindings_app = b.addSystemCommand(&.{ b.graph.zig_exe, "build" });
    build_bindings_app.setCwd(b.path("tests/browser/bindings"));
    build_bindings_app.has_side_effects = true;
    run_browser.step.dependOn(&build_bindings_app.step);
    browser_step.dependOn(&run_browser.step);

    const check_step = addCheckStep(b, build_options_module, test_config_module, optimize);

    // The library has no executable, so `zig build` on its own compiles
    // nothing. Hanging the check off the default and test steps is what makes
    // either command a real signal.
    b.getInstallStep().dependOn(check_step);
    test_step.dependOn(check_step);
}

/// Zig analyses declarations lazily, so `zig build` and `zig build test` only
/// type-check the code they happen to reach. `src/check.zig` references every
/// public declaration in the library; compiling it is what turns the build into
/// a real gate.
fn addCheckStep(
    b: *std.Build,
    build_options_module: *std.Build.Module,
    config_module: *std.Build.Module,
    optimize: std.lang.Optimize,
) *std.Build.Step {
    const check_step = b.step("check", "Type-check every source file in the library");

    verifyCheckRootIsComplete(b, check_step);

    // wasm32-wasi is what ships, and it alone catches target-specific breakage
    // such as invalid `export` signatures. The host target is checked too
    // because the SSR path in HtmlGenerator and File only builds there.
    //
    // Native hosts need two things wasm does not:
    //
    //   link_libc  the SSR path reaches std.heap's C allocator, which is a
    //              compile error without it. macOS links libc implicitly, so
    //              omitting this only fails on Linux — i.e. only in CI.
    //   pic        wasm.zig declares its imports as `extern "env"`. On
    //              x86_64-linux that is a dynamic-library dependency and needs
    //              position-independent code.
    const CheckTarget = struct {
        name: []const u8,
        query: std.Target.Query,
        native_host: bool,
    };
    const targets = [_]CheckTarget{
        .{
            .name = "vapor-check-wasm",
            .query = .{ .cpu_arch = .wasm32, .os_tag = .wasi },
            .native_host = false,
        },
        .{
            .name = "vapor-check-host",
            .query = .{},
            .native_host = true,
        },
        // Explicit Linux, so a macOS developer sees what CI sees.
        .{
            .name = "vapor-check-linux",
            .query = .{ .cpu_arch = .x86_64, .os_tag = .linux, .abi = .gnu },
            .native_host = true,
        },
    };

    for (targets) |check_target| {
        const target = b.resolveTargetQuery(check_target.query);
        const name = check_target.name;
        const theme_module = b.createModule(.{
            .root_source_file = b.path("tests/support/theme.zig"),
            .target = target,
            .optimize = optimize,
        });

        const check_module = b.createModule(.{
            .root_source_file = b.path("src/check.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "build_options", .module = build_options_module },
                .{ .name = "config", .module = config_module },
                .{ .name = "theme", .module = theme_module },
            },
            .link_libc = if (check_target.native_host) true else null,
            .pic = if (check_target.native_host) true else null,
        });

        // tests/support/theme.zig imports "vapor" by name; point it at the same
        // sources the check is compiling so both see one copy of every type.
        theme_module.addImport("vapor", check_module);

        const check_obj = b.addObject(.{
            .name = name,
            .root_module = check_module,
        });

        check_step.dependOn(&check_obj.step);

        // keystone/ lives outside src/ and imports "vapor" as a module, so it
        // gets its own gate against a vapor module rooted at src/root.zig.
        const ks_theme = b.createModule(.{
            .root_source_file = b.path("tests/support/theme.zig"),
            .target = target,
            .optimize = optimize,
        });
        const ks_vapor = b.createModule(.{
            .root_source_file = b.path("src/root.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "build_options", .module = build_options_module },
                .{ .name = "config", .module = config_module },
                .{ .name = "theme", .module = ks_theme },
            },
            .link_libc = if (check_target.native_host) true else null,
            .pic = if (check_target.native_host) true else null,
        });
        ks_theme.addImport("vapor", ks_vapor);
        const ks_check = b.addObject(.{
            .name = b.fmt("keystone-check-{s}", .{name["vapor-check-".len..]}),
            .root_module = b.createModule(.{
                .root_source_file = b.path("keystone/check.zig"),
                .target = target,
                .optimize = optimize,
                .imports = &.{
                    .{ .name = "vapor", .module = ks_vapor },
                    .{ .name = "keystone", .module = b.createModule(.{
                        .root_source_file = b.path("keystone/KeyStone.zig"),
                        .target = target,
                        .optimize = optimize,
                        .imports = &.{.{ .name = "vapor", .module = ks_vapor }},
                    }) },
                },
                .link_libc = if (check_target.native_host) true else null,
                .pic = if (check_target.native_host) true else null,
            }),
        });
        check_step.dependOn(&ks_check.step);
    }

    return check_step;
}

/// Adds `-Ddev` to an app's build, which makes the wasm with Zig's own backend
/// instead of LLVM: far quicker, and it can rebuild only what changed.
///
///   zig build -Ddev --watch -fincremental
///
/// For development. The wasm is larger, and Zig writes no debug info for it, so
/// a crash names functions but no lines. A release stays with LLVM: other
/// optimize modes than debug ignore `-Ddev`.
pub fn addDevOption(b: *std.Build, exe: *std.Build.Step.Compile) void {
    const dev = b.option(bool, "dev", "Build the wasm quickly, for development") orelse false;
    if (!dev or exe.root_module.optimize orelse .debug != .debug) return;
    exe.use_llvm = false;
    exe.use_lld = false;
    // Zig's linker takes a function without a body for a mistake, unless told
    // that the JS runtime has it.
    exe.import_symbols = true;
}

pub const MacAppOptions = struct {
    /// Names the executable, zig-out/macos/<name>.
    name: []const u8,
    /// In the title bar and the menu; `name` if null.
    title: ?[]const u8 = null,
    /// Of the page, in points, the first time the app opens.
    width: u32 = 960,
    height: u32 = 640,
    /// Has the `pub export fn init` that a web build exports.
    root_source_file: std.Build.LazyPath,
    config: std.Build.LazyPath,
    theme: std.Build.LazyPath,
    optimize: std.lang.Optimize,
    /// Font files (TTF, OTF, WOFF or WOFF2) to build into the app, for
    /// `.fontFamily` and icons. Not needed for those in `Vapor.setFonts`.
    fonts: []const std.Build.LazyPath = &.{},
    /// The `font-family` of the body in the app's template.html, such as
    /// "Barlow, sans-serif": for texts that name none. Null is the system font.
    font_family: ?[]const u8 = null,
    /// The stylesheet of the app's icon font, e.g. bootstrap-icons.css. The
    /// font itself goes in `fonts`.
    icon_css: ?std.Build.LazyPath = null,
    /// Files of the app to build in, or folders of them, for `Graphic` and
    /// `Vapor.setFonts`: "assets/logo.svg", "assets/fonts". They are found as on
    /// the site, under "/assets/logo.svg".
    files: []const []const u8 = &.{},
    /// What `Vapor.fetch` of a path, such as "/api/users", is sent to. A site
    /// sends it to where it came from, and an app comes from nowhere. Servers
    /// that check `Origin` see the app as a page there, also when it asks
    /// for a whole URL.
    base_url: ?[]const u8 = null,
    /// What the app imports besides vapor, theme and config.
    imports: []const MacImport = &.{},
    /// Makes a release build an app to open from Finder as well.
    bundle: ?MacBundle = null,
};

/// The `.app` of a release build, zig-out/macos/<title>.app.
pub const MacBundle = struct {
    /// Unique to the app and the same forever, such as "com.example.my-app":
    /// macOS keeps the app's settings and permissions under it.
    id: []const u8,
    /// Numbers with dots, such as "1.2.0".
    version: []const u8 = "1.0.0",
    /// A square PNG of 1024 pixels or more, or an .icns file. Null is the plain
    /// icon macOS gives an app without one.
    icon: ?std.Build.LazyPath = null,
    /// Programs the app starts itself, such as a server of its own. They are in
    /// the app's Contents/Helpers.
    helpers: []const MacHelper = &.{},
};

pub const MacHelper = struct {
    /// Its file name in Contents/Helpers.
    name: []const u8,
    program: std.Build.LazyPath,
};

/// A module the app imports. A web build's modules are made for wasm, so the
/// Mac app needs its own.
pub const MacImport = struct {
    /// What `@import` calls it.
    name: []const u8,
    from: union(enum) {
        /// A dependency in the app's build.zig.zon that takes `target` and
        /// `optimize`. Of its modules it is the one called `name`, or else
        /// the one called as the dependency. It gets the app's vapor, and
        /// its theme and config unless it has its own.
        package: []const u8,
        /// A file of the app's. It can import vapor, theme and config.
        file: std.Build.LazyPath,
        /// Any other module, used as it is, such as build options.
        module: *std.Build.Module,
    },
};

pub const MacApp = struct {
    exe: *std.Build.Step.Compile,
    /// The app's root module.
    app: *std.Build.Module,
    vapor: *std.Build.Module,
    dependency: *std.Build.Dependency,
};

/// Adds the step `macos` to an app's build, which builds the app the wasm is
/// made of as a Mac program (experimental), and `run-macos`, which runs it.
/// Call it from the app's build.zig:
///
///   _ = @import("vapor").addMacApp(b, .{
///       .name = "my_app",
///       .root_source_file = b.path("src/main.zig"),
///       .config = b.path("src/config.zig"),
///       .theme = b.path("src/Theme.zig"),
///       .optimize = optimize,
///   });
///
/// `-Dmac-sign=<certificate>` signs the `.app` of `bundle` for other Macs, as
/// `metal vapor release --mac` does.
///
/// On any other system the steps only say that they need a Mac, and this
/// returns null.
pub fn addMacApp(b: *std.Build, options: MacAppOptions) ?MacApp {
    const build_step = b.step("macos", "Build the app as a Mac program");
    const run_step = b.step("run-macos", "Run the app in a Mac window");
    const certificate = b.option([]const u8, "mac-sign", "Sign the .app with this certificate, a \"Developer ID Application\" by its name or SHA-1, for other Macs");
    if (b.graph.host.result.os.tag != .macos) {
        const needs_mac = b.addFail("building the Mac app needs a Mac");
        build_step.dependOn(&needs_mac.step);
        run_step.dependOn(&needs_mac.step);
        return null;
    }

    const target = b.graph.host;
    const optimize = options.optimize;
    const dependency = b.dependencyFromBuildZig(@This(), .{ .target = target, .optimize = optimize });
    const vapor = dependency.module("vapor");
    const config = b.createModule(.{ .root_source_file = options.config, .target = target, .optimize = optimize });
    const theme = b.createModule(.{
        .root_source_file = options.theme,
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "vapor", .module = vapor }},
    });
    vapor.addImport("config", config);
    vapor.addImport("theme", theme);

    const app = b.createModule(.{
        .root_source_file = options.root_source_file,
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "vapor", .module = vapor },
            .{ .name = "theme", .module = theme },
            .{ .name = "config", .module = config },
        },
    });
    for (options.imports) |import| app.addImport(import.name, switch (import.from) {
        .module => |module| module,
        .file => |file| b.createModule(.{
            .root_source_file = file,
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "vapor", .module = vapor },
                .{ .name = "theme", .module = theme },
                .{ .name = "config", .module = config },
            },
        }),
        .package => |package| module: {
            const modules = b.dependency(package, .{ .target = target, .optimize = optimize }).builder.modules;
            const module = modules.get(import.name) orelse modules.get(package) orelse
                std.debug.panic("addMacApp: the package '{s}' has no module '{s}' or '{s}'", .{ package, import.name, package });
            // A second vapor would have types and state of its own.
            module.addImport("vapor", vapor);
            if (!module.import_table.contains("theme")) module.addImport("theme", theme);
            if (!module.import_table.contains("config")) module.addImport("config", config);
            break :module module;
        },
    });
    const window = b.addOptions();
    window.addOption([]const u8, "title", options.title orelse options.name);
    window.addOption(f64, "width", @floatFromInt(options.width));
    window.addOption(f64, "height", @floatFromInt(options.height));
    window.addOption(?[]const u8, "base_url", options.base_url);
    window.addOption(?[]const u8, "font_family", options.font_family);

    var source: std.ArrayList(u8) = .empty;
    for (options.fonts, 0..) |_, i| source.appendSlice(b.allocator, b.fmt("    @embedFile(\"font{d}\"),\n", .{i})) catch @panic("OOM");
    var file_paths: std.ArrayList(u8) = .empty;
    var file_data: std.ArrayList(u8) = .empty;
    const files = appFiles(b, options.files);
    for (files, 0..) |file, i| {
        file_paths.appendSlice(b.allocator, b.fmt("    \"/{f}\",\n", .{std.zig.fmtString(file)})) catch @panic("OOM");
        file_data.appendSlice(b.allocator, b.fmt("    @embedFile(\"file{d}\"),\n", .{i})) catch @panic("OOM");
    }
    const assets = b.createModule(.{ .root_source_file = b.addWriteFiles().add("assets.zig", b.fmt(
        \\pub const icon_css: ?[]const u8 = {s};
        \\pub const fonts = [_][]const u8{{
        \\{s}}};
        \\pub const file_paths = [_][]const u8{{
        \\{s}}};
        \\pub const file_data = [_][]const u8{{
        \\{s}}};
        \\
    , .{ if (options.icon_css == null) "null" else "@embedFile(\"icon_css\")", source.items, file_paths.items, file_data.items })) });
    for (files, 0..) |file, i| assets.addAnonymousImport(b.fmt("file{d}", .{i}), .{ .root_source_file = b.path(file) });
    if (options.icon_css) |css| assets.addAnonymousImport("icon_css", .{ .root_source_file = css });
    for (options.fonts, 0..) |font, i| assets.addAnonymousImport(b.fmt("font{d}", .{i}), .{ .root_source_file = font });

    const exe = b.addExecutable(.{
        .name = options.name,
        .root_module = b.createModule(.{
            .root_source_file = dependency.path("native/macos_main.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{
                .{ .name = "app", .module = app },
                .{ .name = "vapor-macos", .module = dependency.module("vapor-macos") },
                .{ .name = "options", .module = window.createModule() },
                .{ .name = "assets", .module = assets },
                .{ .name = "theme", .module = theme },
            },
        }),
    });
    // Not in zig-out/bin, which a dev server and a deploy take the site from.
    const install = b.addInstallArtifact(exe, .{ .dest_dir = .{ .override = .{ .custom = "macos" } } });
    build_step.dependOn(&install.step);
    run_step.dependOn(&b.addRunArtifact(exe).step);
    if (options.bundle) |bundle| if (optimize != .debug) {
        build_step.dependOn(addMacBundle(b, dependency, exe, options.title orelse options.name, bundle, certificate));
    };
    return .{ .exe = exe, .app = app, .vapor = vapor, .dependency = dependency };
}

fn addMacBundle(
    b: *std.Build,
    dependency: *std.Build.Dependency,
    exe: *std.Build.Step.Compile,
    title: []const u8,
    bundle: MacBundle,
    certificate: ?[]const u8,
) *std.Build.Step {
    const folder = b.fmt("{s}.app", .{title});
    // The app runs on what it was built for, and newer.
    const oldest = exe.root_module.resolved_target.?.result.os.version_range.semver.min;
    const plist = b.addWriteFiles().add("Info.plist", b.fmt(
        \\<?xml version="1.0" encoding="UTF-8"?>
        \\<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        \\<plist version="1.0">
        \\<dict>
        \\  <key>CFBundleName</key><string>{[title]s}</string>
        \\  <key>CFBundleDisplayName</key><string>{[title]s}</string>
        \\  <key>CFBundleExecutable</key><string>{[exe]s}</string>
        \\  <key>CFBundleIdentifier</key><string>{[id]s}</string>
        \\  <key>CFBundleShortVersionString</key><string>{[version]s}</string>
        \\  <key>CFBundleVersion</key><string>{[version]s}</string>
        \\  <key>CFBundlePackageType</key><string>APPL</string>
        \\  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
        \\{[icon]s}  <key>LSMinimumSystemVersion</key><string>{[oldest]f}</string>
        \\  <key>NSPrincipalClass</key><string>NSApplication</string>
        \\  <key>NSHighResolutionCapable</key><true/>
        \\  <key>NSAppTransportSecurity</key>
        \\  <dict><key>NSAllowsLocalNetworking</key><true/></dict>
        \\</dict>
        \\</plist>
        \\
    , .{
        .title = xmlText(b, title),
        .exe = xmlText(b, exe.name),
        .id = xmlText(b, bundle.id),
        .version = xmlText(b, bundle.version),
        .icon = if (bundle.icon == null) "" else "  <key>CFBundleIconFile</key><string>AppIcon</string>\n",
        .oldest = oldest,
    }));

    const make = b.addSystemCommand(&.{"/bin/sh"});
    make.setName(b.fmt("make {s}", .{folder}));
    make.addFileArg(dependency.path("native/bundle.sh"));
    make.addFileArg(exe.getEmittedBin());
    make.addFileArg(plist);
    const made = make.addOutputDirectoryArg(folder);
    if (bundle.icon) |icon| make.addFileArg(icon) else make.addArg("");
    make.addArg(certificate orelse "-");
    for (bundle.helpers) |helper| {
        make.addArg(helper.name);
        make.addFileArg(helper.program);
    }
    return &b.addInstallDirectory(.{
        .source_dir = made,
        .install_dir = .{ .custom = "macos" },
        .install_subdir = folder,
    }).step;
}

fn xmlText(b: *std.Build, text: []const u8) []const u8 {
    const no_amp = std.mem.replaceOwned(u8, b.allocator, text, "&", "&amp;") catch @panic("OOM");
    return std.mem.replaceOwned(u8, b.allocator, no_amp, "<", "&lt;") catch @panic("OOM");
}

/// `paths`, with what is in a folder instead of the folder.
fn appFiles(b: *std.Build, paths: []const []const u8) []const []const u8 {
    const io = b.graph.io;
    const root = b.root.root_dir.handle;
    var out: std.ArrayList([]const u8) = .empty;
    for (paths) |path| {
        var folder = root.openDir(io, b.pathJoin(&.{ b.root.sub_path, path }), .{ .iterate = true }) catch {
            // A file, or missing, which building it says.
            out.append(b.allocator, path) catch @panic("OOM");
            continue;
        };
        defer folder.close(io);
        var walker = folder.walk(b.allocator) catch @panic("OOM");
        defer walker.deinit();
        const start = out.items.len;
        // Zig remembers what this file decided until something named here changes.
        b.dependOnDirectoryContents(b.path(path));
        while (walker.next(io) catch |err| std.debug.panic("addMacApp: cannot read {s}: {t}", .{ path, err })) |entry| {
            if (entry.kind == .directory) b.dependOnDirectoryContents(b.path(b.pathJoin(&.{ path, entry.path })));
            if (entry.kind != .file or entry.basename[0] == '.') continue;
            out.append(b.allocator, b.fmt("{s}/{s}", .{ std.mem.trimEnd(u8, path, "/"), entry.path })) catch @panic("OOM");
        }
        // The order of a folder is not always the same, and the build's should be.
        std.mem.sort([]const u8, out.items[start..], {}, struct {
            fn before(_: void, a: []const u8, c: []const u8) bool {
                return std.mem.lessThan(u8, a, c);
            }
        }.before);
    }
    return out.items;
}

/// `zig build macos-example` runs native/example in a window; its tests join
/// `test_step`.
fn addMacos(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    build_options_module: *std.Build.Module,
    test_step: *std.Build.Step,
) void {
    const config = b.createModule(.{ .root_source_file = b.path("native/example/config.zig"), .target = target });
    const theme = b.createModule(.{ .root_source_file = b.path("native/example/theme.zig"), .target = target });
    const vapor = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "build_options", .module = build_options_module },
            .{ .name = "config", .module = config },
            .{ .name = "theme", .module = theme },
        },
    });
    theme.addImport("vapor", vapor);
    const macos = b.createModule(.{
        .root_source_file = b.path("native/macos.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{.{ .name = "vapor", .module = vapor }},
    });
    macos.linkFramework("AppKit", .{});
    macos.linkFramework("CoreText", .{});
    const imports: []const std.Build.Module.Import = &.{
        .{ .name = "vapor", .module = vapor },
        .{ .name = "vapor-macos", .module = macos },
        .{ .name = "theme", .module = theme },
    };

    const example = b.addExecutable(.{
        .name = "vapor-macos-example",
        .root_module = b.createModule(.{
            .root_source_file = b.path("native/example/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = imports,
        }),
    });
    const example_step = b.step("macos-example", "Run native/example in a Mac window");
    example_step.dependOn(&b.addRunArtifact(example).step);

    const tests = b.addTest(.{
        .name = "macos-tests",
        .root_module = b.createModule(.{
            .root_source_file = b.path("native/example/test.zig"),
            .target = target,
            .optimize = optimize,
            .imports = imports,
        }),
    });
    const motion_tests = b.addTest(.{
        .name = "native-motion-tests",
        .root_module = b.createModule(.{
            .root_source_file = b.path("native/motion.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "vapor", .module = vapor }},
        }),
    });
    const tests_step = b.step("macos-test", "Test the AppKit host");
    for ([_]*std.Build.Step.Compile{ tests, motion_tests }) |made| {
        test_step.dependOn(&b.addRunArtifact(made).step);
        tests_step.dependOn(&b.addRunArtifact(made).step);
    }
}

/// Fails the check if a file under `src/` is missing from `src/check.zig`,
/// so a new module cannot silently opt out of type-checking.
fn verifyCheckRootIsComplete(b: *std.Build, check_step: *std.Build.Step) void {
    const io = b.graph.io;
    const root = b.root.root_dir.handle;
    b.dependOnFileContents(b.path("src/check.zig"));
    b.dependOnDirectoryContents(b.path("src"));

    const contents = root.readFileAlloc(io, b.pathJoin(&.{ b.root.sub_path, "src/check.zig" }), b.allocator, .limited(1 << 20)) catch |err| {
        std.debug.panic("check: cannot read src/check.zig: {t}", .{err});
    };

    var src_dir = root.openDir(io, b.pathJoin(&.{ b.root.sub_path, "src" }), .{ .iterate = true }) catch |err| {
        std.debug.panic("check: cannot open src/: {t}", .{err});
    };
    defer src_dir.close(io);

    var walker = src_dir.walk(b.allocator) catch @panic("OOM");
    defer walker.deinit();

    var missing = std.array_list.Managed([]const u8).init(b.allocator);

    while (walker.next(io) catch @panic("walk failed")) |entry| {
        if (entry.kind == .directory) b.dependOnDirectoryContents(b.path(b.pathJoin(&.{ "src", entry.path })));
        if (entry.kind != .file) continue;
        if (!std.mem.endsWith(u8, entry.path, ".zig")) continue;
        if (std.mem.eql(u8, entry.path, "check.zig")) continue;

        // Zig import paths use forward slashes regardless of host.
        const import_path = b.allocator.dupe(u8, entry.path) catch @panic("OOM");
        std.mem.replaceScalar(u8, import_path, std.fs.path.sep, '/');

        const needle = b.fmt("@import(\"{s}\")", .{import_path});
        if (std.mem.indexOf(u8, contents, needle) == null) {
            missing.append(import_path) catch @panic("OOM");
        }
    }

    if (missing.items.len == 0) return;

    var message = std.array_list.Managed(u8).init(b.allocator);
    message.appendSlice(b.fmt(
        "{d} source file(s) under src/ are not listed in src/check.zig, so nothing " ++
            "type-checks them. Add each to `modules` (or to `host_only_modules` if it " ++
            "cannot build for wasm):\n",
        .{missing.items.len},
    )) catch @panic("OOM");
    for (missing.items) |path| {
        message.appendSlice(b.fmt("    @import(\"{s}\"),\n", .{path})) catch @panic("OOM");
    }

    const fail = b.addFail(message.items);
    check_step.dependOn(&fail.step);
}

pub const ReleaseOptions = struct {
    /// The app's wasm. Build it with `.small`: it is what visitors download.
    wasm: *std.Build.Step.Compile,
    /// Runs the app's static generator to prerender every page into
    /// `out_dir`. Left null, the site is client-rendered: template.html
    /// becomes its one page, index.html, and the wasm renders every route.
    generate: ?*std.Build.Step.Run = null,
    /// The site directory, relative to the build root. The generator writes
    /// `release/`, so that is the default.
    out_dir: []const u8 = "release",
    /// Files to copy into the site root as they are, e.g. "robots.txt".
    copy: []const []const u8 = &.{},
};

/// Adds the steps that build a site to deploy: the directory is emptied, the
/// pages are written (template.html as index.html, or every page prerendered
/// by `generate`), the wasm is optimized with wasm-opt and compressed with
/// brotli (each when installed), and tools/release.zig gives the wasm, the
/// runtime and the CSS names that change with their contents. The host can
/// then cache `_vapor/` forever and only revalidate the HTML. Point its
/// fallback for paths with no file at index.html (client-rendered) or
/// app.html (prerendered). Returns the last step; make your `release` step
/// depend on it:
///
///   const vapor = @import("vapor");
///   const release = b.step("release", "Build the site to deploy");
///   release.dependOn(vapor.addRelease(b, vapor_dep, .{
///       .wasm = release_exe,
///       // Prerendered pages, only when asked for:
///       .generate = if (generate) b.addRunArtifact(generator_exe) else null,
///       .copy = &.{"robots.txt"},
///   }));
///
/// The pages must load the runtime as "/bundle.min.js", as template.html does.
pub fn addRelease(b: *std.Build, vapor_dep: *std.Build.Dependency, options: ReleaseOptions) *std.Build.Step {
    const tool = b.addExecutable(.{
        .name = "vapor-release",
        .root_module = b.createModule(.{
            .root_source_file = vapor_dep.path("tools/release.zig"),
            .target = b.graph.host,
            .optimize = .safe,
        }),
    });
    // Its paths are relative to the app.
    const site = options.out_dir;

    // A release holds only what this build wrote: pages of removed routes
    // must not linger.
    const clean = b.addRunArtifact(tool);
    clean.setCwd(b.path("."));
    clean.addArgs(&.{ "clean", site });
    clean.has_side_effects = true;
    if (options.generate) |generate| {
        generate.step.dependOn(&clean.step);
        generate.setCwd(b.path("."));
        generate.has_side_effects = true;
    }

    var wasm = options.wasm.getEmittedBin();
    if (b.findProgram(.{ .names = &.{"wasm-opt"} })) |wasm_opt| {
        const opt = b.addSystemCommand(&.{
            wasm_opt,
            "-Oz",
            "--strip-debug",
            "--enable-bulk-memory",
            "--enable-nontrapping-float-to-int",
            "--enable-sign-ext",
            "--enable-mutable-globals",
        });
        opt.addFileArg(wasm);
        opt.addArg("-o");
        wasm = opt.addOutputFileArg("vapor.wasm");
    }

    const fingerprint = b.addRunArtifact(tool);
    fingerprint.setCwd(b.path("."));
    fingerprint.addArgs(&.{ "fingerprint", site });
    fingerprint.addPrefixedFileArg("--wasm=", wasm);
    fingerprint.addPrefixedFileArg("--bundle=", vapor_dep.path("js/dist/bundle.min.js"));
    fingerprint.addPrefixedFileArg("--browser=", vapor_dep.path("js/dist/browser.min.js"));
    if (b.findProgram(.{ .names = &.{"brotli"} })) |brotli| {
        const compress = b.addSystemCommand(&.{ brotli, "-q", "11", "-f", "-o" });
        const br = compress.addOutputFileArg("vapor.wasm.br");
        compress.addFileArg(wasm);
        fingerprint.addPrefixedFileArg("--wasm-br=", br);
    }
    for (options.copy) |file| fingerprint.addPrefixedFileArg("--copy=", b.path(file));
    if (options.generate) |generate| {
        fingerprint.step.dependOn(&generate.step);
    } else {
        fingerprint.addPrefixedFileArg("--shell=", b.path("template.html"));
        fingerprint.addArg("--assets=assets");
        fingerprint.step.dependOn(&clean.step);
    }
    fingerprint.has_side_effects = true;
    return &fingerprint.step;
}
