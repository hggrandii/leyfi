const std = @import("std");
const Io = std.Io;

const roots = [_][]const u8{
    "/Applications",
    "/Applications/Utiliries",
    "/System/Applications",
    "/System/Applications/Utilities",
};

const tcc_db = "/Library/Application Support/com.apple.TCC/TCC.db";

const cf = struct {
    const Allocator = ?*opaque {};
    const Url = *opaque {};
    const Bundle = *opaque {};
    const String = *opaque {};
    const Index = c_long;
    const Boolean = u8;
    const utf8: u32 = 0x8000100;

    extern fn CFURLCreateFromFileSystemRepresentation(allocator: Allocator, buffer: [*]const u8, len: Index, is_directory: Boolean) ?Url;
    extern fn CFBundleCreate(allocator: Allocator, url: Url) ?Bundle;
    extern fn CFBundleGetIdentifier(bundle: Bundle) ?String;
    extern fn CFStringGetCString(string: String, buffer: [*]u8, buffer_size: Index, encoding: u32) Boolean;
    extern fn CFRelease(object: *anyopaque) void;
};

const sql = struct {
    const Db = opaque {};
    const Stmt = opaque {};
    const ok = 0;
    const row = 100;
    const done = 101;
    const open_readonly = 1;

    extern fn sqlite3_open_v2(filename: [*:0]const u8, db: *?*Db, flags: c_int, vfs: ?[*:0]const u8) c_int;
    extern fn sqlite3_close(db: ?*Db) c_int;
    extern fn sqlite3_errmsg(db: ?*Db) [*:0]const u8;
    extern fn sqlite3_prepare_v2(db: ?*Db, query: [*]const u8, len: c_int, stmt: *?*Stmt, tail: ?*[*]const u8) c_int;
    extern fn sqlite3_step(stmt: ?*Stmt) c_int;
    extern fn sqlite3_column_text(stmt: ?*Stmt, col: c_int) ?[*:0]const u8;
    extern fn sqlite3_column_int(stmt: ?*Stmt, col: c_int) c_int;
    extern fn sqlite3_finalize(stmt: ?*Stmt) c_int;
};

pub fn main(init: std.process.Init) !void {
    const io = init.io;

    var buf: [4096]u8 = undefined;
    var stdout_writer = Io.File.stdout().writer(io, &buf);
    const out = &stdout_writer.interface;

    for (roots) |root| try listApps(io, out, root);

    if (init.environ_map.get("HOME")) |home| {
        const user_apps = try std.fmt.allocPrint(init.arena.allocator(), "{s}/Applications", .{home});
        try listApps(io, out, user_apps);
    }

    try out.flush();
}

fn apps(init: std.process.Init, out: *Io.Writer) !void {
    for (roots) |root| try listApps(init.io, out, root);

    if (init.environ_map.get("HOME")) |home| {
        const user_apps = try std.fmt.allocPrint(init.arena.allocator(), "{s}/Applications", .{home});
        try listApps(init.io, out, user_apps);
    }
}

fn listApps(io: Io, out: *Io.Writer, root: []const u8) !void {
    var dir = Io.Dir.openDirAbsolute(io, root, .{ .iterate = true }) catch |err| switch (err) {
        error.FileNotFound => return,
        else => return err,
    };
    defer dir.close(io);

    var path_buf: [Io.Dir.max_path_bytes]u8 = undefined;
    var id_buf: [256]u8 = undefined;

    var it = dir.iterate();
    while (try it.next(io)) |entry| {
        if (!std.mem.endsWith(u8, entry.name, ".app")) continue;
        const path = try std.fmt.bufPrint(&path_buf, "{s}/{s}", .{ root, entry.name });
        const id = bundleId(path, &id_buf) orelse "-";
        try out.print("{s}\t{s}\n", .{ id, path });
    }
}

fn bundleId(path: []const u8, buf: []u8) ?[]const u8 {
    const url = cf.CFURLCreateFromFileSystemRepresentation(null, path.ptr, @intCast(path.len), 1) orelse return null;
    defer cf.CFRelease(url);

    const bundle = cf.CFBundleCreate(null, url) orelse return null;
    defer cf.CFRelease(bundle);

    const id = cf.CFBundleGetIdentifier(bundle) orelse return null;
    if (cf.CFStringGetCString(id, buf.ptr, @intCast(buf.len), cf.utf8) == 0) return null;
    return std.mem.sliceTo(buf, 0);
}

fn perms(out: *Io.Writer) !void {
    var db: ?*sql.Db = null;
    defer _ = sql.sqlite3_close(db);
    if (sql.sqlite3_open_v2(tcc_db, &db, sql.open_readonly, null) != sql.ok) sqlFatal(db);

    const query = "SELECT client, service, auth_value FROM access ORDER BY client, service";
    var stmt: ?*sql.Stmt = null;
    defer _ = sql.sqlite3_finalize(stmt);
    if (sql.sqlite3_prepare_v2(db, query, query.len, &stmt, null) != sql.ok) sqlFatal(db);

    while (true) {
        const rc = sql.sqlite3_step(stmt);
        if (rc == sql.done) break;
        if (rc != sql.row) sqlFatal(db);

        const client = std.mem.span(sql.sqlite3_column_text(stmt, 0) orelse continue);
        const service = std.mem.span(sql.sqlite3_column_text(stmt, 1) orelse continue);
        const auth = sql.sqlite3_column_int(stmt, 2);
        try out.print("{s}\t{s}\t{s}\n", .{ client, serviceName(service), authName(auth) });
    }
}

fn sqlFatal(db: ?*sql.Db) noreturn {
    std.log.info("leyfi: {s}: {s}\n", .{ tcc_db, sql.sqlite3_errmsg(db) });
    std.log.info("leyfi: reading it needs sudo, and Full Disk Access for your terminal\n", .{});
    std.process.exit(1);
}

fn serviceName(service: []const u8) []const u8 {
    const prefix = "kTCCService";
    return if (std.mem.startsWith(u8, service, prefix)) service[prefix.len..] else service;
}

fn authName(auth: c_int) []const u8 {
    return switch (auth) {
        0 => "denied",
        1 => "unknown",
        2 => "allowed",
        3 => "limited",
        else => "?",
    };
}
