const std = @import("std");
const Io = std.Io;

const roots = [_][]const u8{
    "/Applications",
    "/Applications/Utiliries",
    "/System/Applications",
    "/System/Applications/Utilities",
};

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
