//! Who the user is, and where their files go.
//!
//! Every answer here is derived from an `Env`, so a caller passes the
//! environment it wants read and a test passes one it made up.
//!
//! The XDG base directories are honoured on every platform, because a user who
//! sets `XDG_CONFIG_HOME` means it. Absent them, POSIX nests under `~/.config`
//! and `~/.local`, and Windows nests under `%LOCALAPPDATA%` -- where a program's
//! data belongs there, and where `~/.local/share` would be a POSIX habit
//! carried somewhere it means nothing.

const std = @import("std");
const builtin = @import("builtin");

const Env = @import("env.zig").Env;
const path = @import("path.zig");

pub const Error = error{ NoHomeDir, OutOfMemory };

/// The user's home directory. `HOME` on POSIX, `USERPROFILE` on Windows;
/// `HOME` is honoured there too, since a POSIX-ish shell may well have set it
/// -- but only when it names an unambiguous Windows path
/// (`isUnambiguousWindowsAbsolute`), so a POSIX-form `HOME` left behind by Git
/// Bash or MSYS2 (`/c/Users/me`) falls through to `USERPROFILE` instead of
/// resolving against whatever drive happens to be current.
pub fn home(arena: std.mem.Allocator, env: Env) Error![]u8 {
    return homeFor(arena, env, builtin.os.tag);
}

/// `home`, resolved against a named OS rather than the host's -- see the `*For`
/// forms below for why.
pub fn homeFor(arena: std.mem.Allocator, env: Env, os: std.Target.Os.Tag) Error![]u8 {
    if (env.get(arena, "HOME")) |v| {
        if (os != .windows or isUnambiguousWindowsAbsolute(v)) return v;
        arena.free(v);
    }
    if (env.get(arena, "USERPROFILE")) |v| return v;
    return error.NoHomeDir;
}

/// A Windows path absolute regardless of the process's current drive: one
/// naming a drive letter (`C:\x`), or a UNC or device path. `isAbsoluteFor`
/// alone will not do here -- Windows (and `std.Io.Dir.path.isAbsoluteWindows`
/// after it) also calls a driveless rooted path like `/x` "absolute", but only
/// relative to whichever drive happens to be current, so it names no stable
/// home.
fn isUnambiguousWindowsAbsolute(p: []const u8) bool {
    return switch (std.Io.Dir.path.getWin32PathType(u8, p)) {
        .drive_absolute, .unc_absolute, .local_device, .root_local_device => true,
        .relative, .rooted, .drive_relative => false,
    };
}

/// The user's login name, or null when the environment names none.
pub fn username(arena: std.mem.Allocator, env: Env) ?[]u8 {
    if (env.get(arena, "USER")) |v| return v;
    if (env.get(arena, "USERNAME")) |v| return v;
    return null;
}

/// The machine's hostname, or null when it cannot be determined.
///
/// `std.posix.gethostname` does not exist on Windows -- `HOST_NAME_MAX` is not
/// even a number there -- so the machine name comes from the environment, as
/// the username and home do.
pub fn hostname(arena: std.mem.Allocator, env: Env) ?[]u8 {
    if (builtin.os.tag == .windows) return env.get(arena, "COMPUTERNAME");

    var buf: [std.posix.HOST_NAME_MAX]u8 = undefined;
    const name = std.posix.gethostname(&buf) catch return null;
    return arena.dupe(u8, name) catch null;
}

/// `$XDG_CONFIG_HOME`, else `%LOCALAPPDATA%` on Windows, else `~/.config`.
pub fn configHome(arena: std.mem.Allocator, env: Env) Error![]u8 {
    return configHomeFor(arena, env, builtin.os.tag);
}

/// `$XDG_DATA_HOME`, else `%LOCALAPPDATA%` on Windows, else `~/.local/share`.
pub fn dataHome(arena: std.mem.Allocator, env: Env) Error![]u8 {
    return dataHomeFor(arena, env, builtin.os.tag);
}

/// `$XDG_STATE_HOME`, else `%LOCALAPPDATA%` on Windows, else `~/.local/state`.
pub fn stateHome(arena: std.mem.Allocator, env: Env) Error![]u8 {
    return stateHomeFor(arena, env, builtin.os.tag);
}

/// `$XDG_CACHE_HOME`, else `%LOCALAPPDATA%` on Windows, else `~/.cache`.
pub fn cacheHome(arena: std.mem.Allocator, env: Env) Error![]u8 {
    return cacheHomeFor(arena, env, builtin.os.tag);
}

/// Which base directory. `baseDirIn` takes one of these with a home already in
/// hand, for a caller that resolves home its own way (a default of its own
/// where the environment names none, say).
pub const Base = enum {
    config,
    data,
    state,
    cache,

    fn xdgName(self: Base) []const u8 {
        return switch (self) {
            .config => "XDG_CONFIG_HOME",
            .data => "XDG_DATA_HOME",
            .state => "XDG_STATE_HOME",
            .cache => "XDG_CACHE_HOME",
        };
    }

    fn fallback(self: Base) []const u8 {
        return switch (self) {
            .config => ".config",
            .data => ".local/share",
            .state => ".local/state",
            .cache => ".cache",
        };
    }
};

/// The `*For` forms resolve against a named OS rather than the host's, so a
/// test can pin every platform's answer from whichever one it runs on -- the
/// resolution differs only in which variables it consults.
pub fn configHomeFor(arena: std.mem.Allocator, env: Env, os: std.Target.Os.Tag) Error![]u8 {
    return baseDir(arena, env, os, .config);
}

pub fn dataHomeFor(arena: std.mem.Allocator, env: Env, os: std.Target.Os.Tag) Error![]u8 {
    return baseDir(arena, env, os, .data);
}

pub fn stateHomeFor(arena: std.mem.Allocator, env: Env, os: std.Target.Os.Tag) Error![]u8 {
    return baseDir(arena, env, os, .state);
}

pub fn cacheHomeFor(arena: std.mem.Allocator, env: Env, os: std.Target.Os.Tag) Error![]u8 {
    return baseDir(arena, env, os, .cache);
}

/// A base directory resolved against a home the caller already has, so a
/// program that keeps its own answer for "no home in the environment" does not
/// have to reimplement the rest of the resolution to use it.
pub fn baseDirIn(
    gpa: std.mem.Allocator,
    env: Env,
    os: std.Target.Os.Tag,
    base: Base,
    home_dir: []const u8,
) Error![]u8 {
    // The XDG spec calls a relative base invalid and says to ignore it. Honour
    // that: returning it would hand back a path that resolves against whatever
    // directory the process happens to be sitting in.
    if (env.get(gpa, base.xdgName())) |v| {
        if (isAbsoluteFor(os, v)) return v;
        gpa.free(v);
    }
    if (os == .windows) {
        if (env.get(gpa, "LOCALAPPDATA")) |v| {
            if (isAbsoluteFor(os, v)) return v;
            gpa.free(v);
        }
    }
    return path.joinRel(gpa, home_dir, base.fallback());
}

/// Absolute by the named platform's rules, not the host's: `C:\x` is absolute
/// on Windows and nowhere else, and a resolution pinned to one OS has to judge
/// it the way that OS would.
fn isAbsoluteFor(os: std.Target.Os.Tag, p: []const u8) bool {
    return if (os == .windows)
        std.Io.Dir.path.isAbsoluteWindows(p)
    else
        std.Io.Dir.path.isAbsolutePosix(p);
}

/// A base directory named for one application: `<base>/<app>`.
pub fn appDir(arena: std.mem.Allocator, base: []const u8, app: []const u8) Error![]u8 {
    return path.joinRel(arena, base, app);
}

fn baseDir(gpa: std.mem.Allocator, env: Env, os: std.Target.Os.Tag, base: Base) Error![]u8 {
    // Only the home is intermediate; an XDG or LOCALAPPDATA hit returns without
    // ever needing it, so it is resolved once and released either way.
    const h = try homeFor(gpa, env, os);
    defer gpa.free(h);
    return baseDirIn(gpa, env, os, base, h);
}

/// True when `p` is a home-relative tilde path: `~` alone, or `~` followed by
/// a path separator.
///
/// Which bytes separate is the platform's business, not the convention's:
/// `/` everywhere, and `\` additionally on Windows, where PowerShell hands
/// `~\x` to a native program verbatim and backslash is what a user there
/// types. On POSIX a backslash is an ordinary filename byte, so `~\x` names a
/// relative path and must stay one.
///
/// `~user` is deliberately not one of these. Resolving another account's home
/// is not portable, so it passes through for the caller to accept or refuse
/// rather than being silently read as a directory named `~user`.
fn isTildeHome(p: []const u8) bool {
    if (p.len == 0 or p[0] != '~') return false;
    if (p.len == 1) return true;
    return std.Io.Dir.path.isSep(p[1]);
}

/// Expands a leading `~` against a home the caller already has -- the
/// counterpart to `baseDirIn`, for a program that keeps its own answer for
/// "no home in the environment" and must not have a second one derived
/// behind its back. Any other path, absolute or relative, is returned
/// unchanged.
/// Cannot fail with `NoHomeDir`: the home arrives from the caller, so
/// allocation is the only way this goes wrong. The narrower set is the point
/// -- a caller that already knows it has a home should not have to handle,
/// or silently carry, an error it can never receive.
pub fn expandTildeIn(
    gpa: std.mem.Allocator,
    home_dir: []const u8,
    p: []const u8,
) std.mem.Allocator.Error![]u8 {
    if (!isTildeHome(p)) return gpa.dupe(u8, p);
    if (p.len == 1) return gpa.dupe(u8, home_dir);
    // The tail keeps whichever separator it arrived with: `joinRel` splits a
    // `/`-delimited tail into segments, and a `\`-delimited one is already
    // in the native form of the only platform that produces it.
    return path.joinRel(gpa, home_dir, p[2..]);
}

/// `expandTildeIn` against the environment's home.
pub fn expandTilde(gpa: std.mem.Allocator, env: Env, p: []const u8) Error![]u8 {
    if (!isTildeHome(p)) return gpa.dupe(u8, p);
    const h = try home(gpa, env);
    defer gpa.free(h);
    return expandTildeIn(gpa, h, p);
}

/// Contracts a leading home into `~`, the inverse of `expandTilde`: for prose
/// a human reads, never for a path a shell will consume -- neither bash nor
/// fish expands a tilde that arrives from a command substitution.
///
/// The byte after the matched home must be a separator, so `/home/melon` is
/// left alone rather than mangled against `/home/me`.
pub fn contractTilde(gpa: std.mem.Allocator, env: Env, p: []const u8) Error![]u8 {
    const h_raw = home(gpa, env) catch return gpa.dupe(u8, p);
    defer gpa.free(h_raw);

    const h = std.mem.trimEnd(u8, h_raw, "/\\");
    if (h.len == 0 or !std.mem.startsWith(u8, p, h)) return gpa.dupe(u8, p);

    const rest = p[h.len..];
    if (rest.len == 0) return gpa.dupe(u8, "~");
    if (!std.Io.Dir.path.isSep(rest[0]) and rest[0] != '/') return gpa.dupe(u8, p);
    return gpa.print("~{s}", .{rest});
}

const testing = std.testing;

/// A home value the native-tag `home`/`expandTilde`/`contractTilde` paths will
/// actually accept from the host running the test: Windows rejects a
/// driveless `HOME`, so a fixture shared across platforms has to be
/// drive-lettered there and POSIX-shaped everywhere else.
const native_home = if (builtin.os.tag == .windows) "C:\\Users\\me" else "/home/me";

fn envOf(a: std.mem.Allocator, pairs: []const [2][]const u8) !Env {
    const map = try a.create(std.process.Environ.Map);
    map.* = std.process.Environ.Map.init(a);
    for (pairs) |p| try map.put(p[0], p[1]);
    return .{ .map = map };
}

test "home: HOME, then USERPROFILE, then an error" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    try testing.expectEqualStrings(native_home, try home(a, try envOf(a, &.{.{ "HOME", native_home }})));
    try testing.expectEqualStrings(
        "C:\\Users\\me",
        try home(a, try envOf(a, &.{.{ "USERPROFILE", "C:\\Users\\me" }})),
    );
    try testing.expectError(error.NoHomeDir, home(a, try envOf(a, &.{})));
}

test "homeFor: a POSIX-form HOME on Windows loses to USERPROFILE" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const cases = [_]struct {
        name: []const u8,
        os: std.Target.Os.Tag,
        home_var: []const u8,
        want: []const u8,
    }{
        .{
            .name = "windows: a POSIX-form HOME falls through to USERPROFILE",
            .os = .windows,
            .home_var = "/c/Users/me",
            .want = "C:\\Users\\me",
        },
        .{
            .name = "windows: an absolute HOME wins over USERPROFILE",
            .os = .windows,
            .home_var = "C:\\Users\\other",
            .want = "C:\\Users\\other",
        },
        .{
            .name = "linux: HOME wins over USERPROFILE, shape unchecked",
            .os = .linux,
            .home_var = "/c/Users/me",
            .want = "/c/Users/me",
        },
        .{
            .name = "macos: HOME wins over USERPROFILE, shape unchecked",
            .os = .macos,
            .home_var = "/c/Users/me",
            .want = "/c/Users/me",
        },
    };

    for (cases) |c| {
        const env = try envOf(a, &.{
            .{ "HOME", c.home_var },
            .{ "USERPROFILE", "C:\\Users\\me" },
        });
        errdefer std.debug.print("case failed: {s}\n", .{c.name});
        try testing.expectEqualStrings(c.want, try homeFor(a, env, c.os));
    }
}

test "configHome: XDG wins over every default" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const env = try envOf(a, &.{
        .{ "HOME", native_home },
        .{ "XDG_CONFIG_HOME", "/custom/config" },
    });
    try testing.expectEqualStrings("/custom/config", try configHome(a, env));
}

test "baseDir: an empty XDG value falls back to the default, not the cwd" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const env = try envOf(a, &.{
        .{ "HOME", native_home },
        .{ "XDG_STATE_HOME", "" },
    });
    const want = try std.Io.Dir.path.join(a, &.{ native_home, ".local", "state" });
    try testing.expectEqualStrings(want, try stateHome(a, env));
}

test "expandTilde: a backslash separates only where the platform says so" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const env = try envOf(a, &.{.{ "HOME", native_home }});

    // Windows: `~\x` is what a PowerShell user types, and PowerShell hands
    // `~` to a native program verbatim, so expanding it here is the only
    // thing that makes the spelling work at all.
    //
    // POSIX: a backslash is an ordinary filename byte. `~\x` names a
    // relative path whose first component is literally `~\x`, and rewriting
    // it would change which file a legal path refers to.
    if (@import("builtin").os.tag == .windows) {
        const want = try std.Io.Dir.path.join(a, &.{ native_home, "Code\\x" });
        try testing.expectEqualStrings(want, try expandTilde(a, env, "~\\Code\\x"));
    } else {
        try testing.expectEqualStrings("~\\Code\\x", try expandTilde(a, env, "~\\Code\\x"));
    }
}

test "expandTildeIn: expands against a home the caller already holds" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // No Env at all: a program with its own answer for "no home named" must
    // not have a second one derived behind its back.
    try testing.expectEqualStrings(native_home, try expandTildeIn(a, native_home, "~"));
    const want = try std.Io.Dir.path.join(a, &.{ native_home, "Code", "x" });
    try testing.expectEqualStrings(want, try expandTildeIn(a, native_home, "~/Code/x"));

    // Untouched: absolute, plainly relative, and another account's home.
    try testing.expectEqualStrings("/etc/hosts", try expandTildeIn(a, native_home, "/etc/hosts"));
    try testing.expectEqualStrings("Code/x", try expandTildeIn(a, native_home, "Code/x"));
    try testing.expectEqualStrings("~notme/x", try expandTildeIn(a, native_home, "~notme/x"));
    // A file whose name merely starts with a tilde is not a home reference.
    try testing.expectEqualStrings("~backup", try expandTildeIn(a, native_home, "~backup"));
}

test "expandTilde: ~ and ~/x expand; anything else passes through" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const env = try envOf(a, &.{.{ "HOME", native_home }});

    try testing.expectEqualStrings(native_home, try expandTilde(a, env, "~"));

    const want = try std.Io.Dir.path.join(a, &.{ native_home, "Code", "x" });
    try testing.expectEqualStrings(want, try expandTilde(a, env, "~/Code/x"));

    try testing.expectEqualStrings("/etc/hosts", try expandTilde(a, env, "/etc/hosts"));
    try testing.expectEqualStrings("~notme/x", try expandTilde(a, env, "~notme/x"));
}

test "contractTilde: the home prefix becomes ~, and a shared prefix is left alone" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const env = try envOf(a, &.{.{ "HOME", native_home }});

    // contractTilde copies the matched tail's separator through verbatim, so
    // the expectation has to use whichever one the fixture path actually
    // carries -- the platform's native one, not a hardcoded `/`.
    try testing.expectEqualStrings(
        "~" ++ [1]u8{std.Io.Dir.path.sep} ++ "Code",
        try contractTilde(a, env, native_home ++ [1]u8{std.Io.Dir.path.sep} ++ "Code"),
    );
    try testing.expectEqualStrings("~", try contractTilde(a, env, native_home));
    // A sibling that merely shares the prefix is not under home.
    const sibling = native_home ++ "lon" ++ [1]u8{std.Io.Dir.path.sep} ++ "x";
    try testing.expectEqualStrings(sibling, try contractTilde(a, env, sibling));
    try testing.expectEqualStrings("/etc/hosts", try contractTilde(a, env, "/etc/hosts"));
}

test "contractTilde: no home leaves the path untouched" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const env = try envOf(a, &.{});
    try testing.expectEqualStrings("/home/me/x", try contractTilde(a, env, "/home/me/x"));
}

test "the *For forms pin every platform's answer from any host" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const env = try envOf(a, &.{
        .{ "HOME", "/home/me" },
        .{ "USERPROFILE", "C:\\Users\\me" },
        .{ "LOCALAPPDATA", "C:\\Users\\me\\AppData\\Local" },
    });

    // Windows roots under LOCALAPPDATA; POSIX ignores it entirely.
    try testing.expectEqualStrings(
        "C:\\Users\\me\\AppData\\Local",
        try dataHomeFor(a, env, .windows),
    );
    const posix_want = try std.Io.Dir.path.join(a, &.{ "/home/me", ".local", "share" });
    try testing.expectEqualStrings(posix_want, try dataHomeFor(a, env, .linux));
    try testing.expectEqualStrings(posix_want, try dataHomeFor(a, env, .macos));
}

test "a relative XDG base is invalid, and ignored" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    for ([_][]const u8{ "", "relative/cfg" }) |bad| {
        const env = try envOf(a, &.{ .{ "HOME", "/home/me" }, .{ "XDG_CONFIG_HOME", bad } });
        const want = try std.Io.Dir.path.join(a, &.{ "/home/me", ".config" });
        try testing.expectEqualStrings(want, try configHomeFor(a, env, .linux));
    }
}

test "XDG wins even on Windows" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const env = try envOf(a, &.{
        .{ "USERPROFILE", "C:\\Users\\me" },
        .{ "LOCALAPPDATA", "C:\\Users\\me\\AppData\\Local" },
        .{ "XDG_CONFIG_HOME", "C:\\custom" },
    });
    try testing.expectEqualStrings("C:\\custom", try configHomeFor(a, env, .windows));
}
