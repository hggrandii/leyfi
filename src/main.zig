const std = @import("std");
const Io = std.Io;

const roots = [_][]const u8{
    "/Applications",
    "/Applications/Utiliries",
    "/System/Applications",
    "/System/Applications/Utilities",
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

    var it = dir.iterate();
    while (try it.next(io)) |entry| {
        if (!std.mem.endsWith(u8, entry.name, ".app")) continue;
        try out.print("{s}/{s}\n", .{ root, entry.name });
    }
}
