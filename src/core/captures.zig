//! Whole acquisitions kept for review before their frames join a roll. Source pixels live once
//! in the roll's scans folder. The review keeps small previews and editable boxes separately.
const std = @import("std");
const image = @import("image.zig");
const roll = @import("roll.zig");
const scan = @import("../scan/root.zig");
const infrared = @import("infrared.zig");
const pnm = @import("../io/pnm.zig");
const tiff = @import("../io/codecs/tiff.zig");
const json_file = @import("json_file.zig");

pub const folder = "captures";
const preview_longest = 1600;
const metadata_limit = 1 << 20;
pub const Page = struct {
    id: u32,
    width: usize,
    height: usize,
    dpi: [2]f32,
    area: scan.Area,
    infrared: bool,
    assigned: bool = false,
    native_dpi: ?[2]f32 = null,

    pub fn name(page: Page, buffer: []u8, extension: []const u8) ![]const u8 {
        return std.fmt.bufPrint(buffer, "capture-{d:0>6}{s}", .{ page.id, extension });
    }

    pub fn path(page: Page, gpa: std.mem.Allocator, roll_path: []const u8, kind: enum { metadata, settings, preview, rgb, ir, native_rgb, native_ir }) ![]u8 {
        var buffer: [80]u8 = undefined;
        const directory = switch (kind) {
            .metadata, .settings => folder,
            .preview => roll.thumbs_dir,
            .rgb, .ir, .native_rgb, .native_ir => roll.scans_dir,
        };
        const extension = switch (kind) {
            .metadata => ".json",
            .settings => ".preview.json",
            .preview => ".ppm",
            .rgb => ".tif",
            .ir => ".ir.tif",
            .native_rgb => ".native.tiff",
            .native_ir => ".native.ir.tif",
        };
        return std.fs.path.join(gpa, &.{ roll_path, directory, try page.name(&buffer, extension) });
    }

    pub fn save(page: Page, gpa: std.mem.Allocator, io: std.Io, roll_path: []const u8) !void {
        const path_ = try page.path(gpa, roll_path, .metadata);
        defer gpa.free(path_);
        try json_file.write(gpa, io, path_, page);
    }
};

pub fn list(gpa: std.mem.Allocator, io: std.Io, roll_path: []const u8) ![]Page {
    const directory = try std.fs.path.join(gpa, &.{ roll_path, folder });
    defer gpa.free(directory);
    var dir = std.Io.Dir.cwd().openDir(io, directory, .{ .iterate = true }) catch |err| switch (err) {
        error.FileNotFound => return gpa.alloc(Page, 0),
        else => return err,
    };
    defer dir.close(io);
    var pages: std.ArrayList(Page) = .empty;
    errdefer pages.deinit(gpa);
    var each = dir.iterate();
    while (try each.next(io)) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.name, ".json") or std.mem.endsWith(u8, entry.name, ".preview.json")) continue;
        const stem = std.fs.path.stem(entry.name);
        if (!std.mem.startsWith(u8, stem, "capture-")) continue;
        const id = std.fmt.parseInt(u32, stem["capture-".len..], 10) catch continue;
        const bytes = try dir.readFileAlloc(io, entry.name, gpa, .limited(metadata_limit));
        defer gpa.free(bytes);
        const parsed = try std.json.parseFromSlice(Page, gpa, bytes, .{ .ignore_unknown_fields = true });
        defer parsed.deinit();
        const page = parsed.value;
        if (page.id != id or page.width == 0 or page.height == 0 or !validDpi(page.dpi)) return error.InvalidCapture;
        try pages.append(gpa, page);
    }
    std.mem.sort(Page, pages.items, {}, struct {
        fn less(_: void, a: Page, b: Page) bool {
            return a.id < b.id;
        }
    }.less);
    return pages.toOwnedSlice(gpa);
}

fn validDpi(dpi: [2]f32) bool {
    return std.math.isFinite(dpi[0]) and std.math.isFinite(dpi[1]) and dpi[0] > 0 and dpi[1] > 0;
}

/// Saves pixels before notifying the window. No frames are added to the roll here. The scan
/// thread does the encoding and IR registration, so neither holds up the interface.
pub fn keep(gpa: std.mem.Allocator, io: std.Io, roll_path: []const u8, picture: scan.Image) !Page {
    return keepWithNative(gpa, io, roll_path, picture, null);
}

/// The native pixel files, when present, were spooled before making these working pixels.
pub fn keepWithNative(gpa: std.mem.Allocator, io: std.Io, roll_path: []const u8, picture: scan.Image, native: ?roll.NativeArchive) !Page {
    if (!validDpi(picture.dpi) or picture.scan.width == 0 or picture.scan.height == 0) return error.InvalidCapture;
    const pages = try list(gpa, io, roll_path);
    defer gpa.free(pages);
    var id: u32 = if (pages.len == 0) 1 else std.math.add(u32, pages[pages.len - 1].id, 1) catch return error.TooManyCaptures;
    var page: Page = undefined;
    while (true) : (id = std.math.add(u32, id, 1) catch return error.TooManyCaptures) {
        page = .{ .id = id, .width = picture.scan.width, .height = picture.scan.height, .dpi = picture.dpi, .area = .{ .x = picture.area.x, .y = picture.area.y, .width = @as(f32, @floatFromInt(picture.scan.width)) * 25.4 / picture.dpi[0], .height = @as(f32, @floatFromInt(picture.scan.height)) * 25.4 / picture.dpi[1] }, .infrared = picture.infrared != null, .native_dpi = if (native) |a| a.dpi else null };
        var occupied = false;
        inline for (.{ .metadata, .settings, .preview, .rgb, .ir, .native_rgb, .native_ir }) |kind| {
            const path_ = try page.path(gpa, roll_path, kind);
            defer gpa.free(path_);
            if (std.Io.Dir.cwd().access(io, path_, .{})) |_| {
                occupied = true;
            } else |err| switch (err) {
                error.FileNotFound => {},
                else => return err,
            }
        }
        if (!occupied) break;
    }
    errdefer discard(gpa, io, roll_path, page, false) catch {};
    const rgb_path = try page.path(gpa, roll_path, .rgb);
    defer gpa.free(rgb_path);
    {
        const bytes = try roll.encodeRaw(gpa, picture.scan, picture.dpi[0]);
        defer gpa.free(bytes);
        try replace(gpa, io, rgb_path, bytes);
    }
    if (picture.infrared) |plane| {
        if (plane.width != picture.scan.width or plane.height != picture.scan.height) return error.InfraredSize;
        const shift = try infrared.alignment(gpa, picture.scan, plane);
        var aligned = try infrared.aligned(gpa, plane, shift);
        defer aligned.deinit(gpa);
        const bytes = try tiff.writePlane(gpa, aligned, .{ .dpi = picture.dpi[0] });
        defer gpa.free(bytes);
        const path_ = try page.path(gpa, roll_path, .ir);
        defer gpa.free(path_);
        try replace(gpa, io, path_, bytes);
    }
    var preview = try image.downscale(gpa, picture.scan, preview_longest);
    defer preview.deinit(gpa);
    const bytes = try pnm.write(gpa, u16, preview);
    defer gpa.free(bytes);
    const preview_path = try page.path(gpa, roll_path, .preview);
    defer gpa.free(preview_path);
    try replace(gpa, io, preview_path, bytes);
    if (native) |archive| {
        const path_ = try page.path(gpa, roll_path, .native_rgb);
        defer gpa.free(path_);
        try std.Io.Dir.cwd().rename(archive.rgb, std.Io.Dir.cwd(), path_, io);
        if (archive.ir) |ir_path| {
            const to = try page.path(gpa, roll_path, .native_ir);
            defer gpa.free(to);
            try std.Io.Dir.cwd().rename(ir_path, std.Io.Dir.cwd(), to, io);
        }
    }
    // Publish metadata last: a listed capture always has its pixels and preview on disk.
    try page.save(gpa, io, roll_path);
    return page;
}

fn replace(gpa: std.mem.Allocator, io: std.Io, path: []const u8, bytes: []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    try json_file.replace(arena.allocator(), io, path, bytes);
}

pub fn readPreview(gpa: std.mem.Allocator, io: std.Io, roll_path: []const u8, page: Page) !image.Scan {
    const path_ = try page.path(gpa, roll_path, .preview);
    defer gpa.free(path_);
    const bytes = try std.Io.Dir.cwd().readFileAlloc(io, path_, gpa, .limited(32 << 20));
    defer gpa.free(bytes);
    return pnm.read(gpa, bytes);
}

/// Maps a reviewed rectangle to the original pixels. Each axis is scaled separately:
/// reducing a long strip rounds its preview width and height by different amounts.
pub fn toPixels(area: image.Area, from: [2]usize, to: [2]usize) !image.Area {
    if (!area.fitsIn(from[0], from[1]) or to[0] == 0 or to[1] == 0) return error.CropOutsideImage;
    const scale = [2]f64{ @as(f64, @floatFromInt(to[0])) / @as(f64, @floatFromInt(from[0])), @as(f64, @floatFromInt(to[1])) / @as(f64, @floatFromInt(from[1])) };
    const x: usize = @intFromFloat(@min(@as(f64, @floatFromInt(to[0] - 1)), @round(@as(f64, @floatFromInt(area.x)) * scale[0])));
    const y: usize = @intFromFloat(@min(@as(f64, @floatFromInt(to[1] - 1)), @round(@as(f64, @floatFromInt(area.y)) * scale[1])));
    const right: usize = @intFromFloat(@min(@as(f64, @floatFromInt(to[0])), @round(@as(f64, @floatFromInt(area.x + area.width)) * scale[0])));
    const bottom: usize = @intFromFloat(@min(@as(f64, @floatFromInt(to[1])), @round(@as(f64, @floatFromInt(area.y + area.height)) * scale[1])));
    return .{ .x = x, .y = y, .width = @max(right -| x, 1), .height = @max(bottom -| y, 1) };
}

/// `protected` means frames already refer to the source. Removing its review must then keep the
/// shared RGB, IR and thumbnail. The caller checks the roll's frames, not just metadata.
pub fn discard(gpa: std.mem.Allocator, io: std.Io, roll_path: []const u8, page: Page, protected: bool) !void {
    const kinds = .{ .settings, .preview, .rgb, .ir, .native_rgb, .native_ir, .metadata };
    inline for (kinds) |kind| {
        if (!protected or kind == .metadata or kind == .settings) {
            const path_ = try page.path(gpa, roll_path, kind);
            defer gpa.free(path_);
            std.Io.Dir.cwd().deleteFile(io, path_) catch |err| switch (err) {
                error.FileNotFound => {},
                else => return err,
            };
        }
    }
}

test "review rectangles use both preview scales, including half frames and panoramic crops" {
    const whole: image.Area = .{ .x = 0, .y = 0, .width = 556, .height = 1600 };
    try std.testing.expectEqual(image.Area.whole(2548, 7328), try toPixels(whole, .{ 556, 1600 }, .{ 2548, 7328 }));
    const half = try toPixels(.{ .x = 100, .y = 300, .width = 180, .height = 240 }, .{ 556, 1600 }, .{ 2548, 7328 });
    try std.testing.expectEqual(image.Area{ .x = 458, .y = 1374, .width = 825, .height = 1099 }, half);
    const pano = try toPixels(.{ .x = 80, .y = 700, .width = 400, .height = 100 }, .{ 556, 1600 }, .{ 2548, 7328 });
    try std.testing.expect(pano.width > pano.height * 3);
    try std.testing.expectError(error.CropOutsideImage, toPixels(.{ .x = 555, .y = 0, .width = 2, .height = 1 }, .{ 556, 1600 }, .{ 2548, 7328 }));
}

test "a capture survives reopening, adds only reviewed frames and keeps shared RGB and infrared" {
    const gpa = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const library = try tmp.dir.realPathFileAlloc(io, ".", gpa);
    defer gpa.free(library);
    var r = try roll.Roll.create(gpa, io, library, .{ .name = "Strips" });
    defer r.close();
    var rgb = try image.Scan.init(gpa, 12, 32);
    defer rgb.deinit(gpa);
    for (rgb.pixels, 0..) |*pixel, i| pixel.* = @splat(@intCast(1000 + i));
    var ir = try image.Plane.init(gpa, 12, 32);
    defer ir.deinit(gpa);
    for (ir.pixels) |*pixel| pixel.* = .{50000};
    const page = try keep(gpa, io, r.path, .{ .scan = rgb, .depth = .sixteen, .dpi = .{ 100, 200 }, .area = .{ .x = 0, .y = 0, .width = 100, .height = 999 }, .infrared = ir });
    try std.testing.expectEqual(@as(usize, 0), r.frames.items.len);
    try std.testing.expectApproxEqAbs(@as(f32, 32.0 * 25.4 / 200.0), page.area.height, 0.00001);
    const pages = try list(gpa, io, r.path);
    defer gpa.free(pages);
    try std.testing.expectEqualSlices(Page, &.{page}, pages);
    var preview = try readPreview(gpa, io, r.path, page);
    defer preview.deinit(gpa);
    try std.testing.expectEqualSlices([3]u16, rgb.pixels, preview.pixels);
    var name: [80]u8 = undefined;
    var plane_name: [80]u8 = undefined;
    const regions = [_]image.Area{ .{ .x = 1, .y = 2, .width = 8, .height = 10 }, .{ .x = 2, .y = 15, .width = 7, .height = 12 } };
    const added = try r.addCaptured(gpa, io, try page.name(&name, ".tif"), try page.name(&plane_name, ".ir.tif"), page.width, page.height, page.dpi[0], &regions, 1, null);
    try std.testing.expectEqual(@as(usize, 2), added.count);
    const retry = try r.addCaptured(gpa, io, try page.name(&name, ".tif"), try page.name(&plane_name, ".ir.tif"), page.width, page.height, page.dpi[0], &regions, 1, null);
    try std.testing.expectEqual(@as(usize, 0), retry.count);
    var reopened = try roll.Roll.open(gpa, io, r.path);
    defer reopened.close();
    try std.testing.expectEqual(@as(usize, 2), reopened.frames.items.len);
    for (reopened.frames.items, regions) |frame, area| {
        try std.testing.expectEqual(area, frame.crop.?);
        try std.testing.expectEqualStrings(try page.name(&name, ".tif"), frame.scan.?);
        try std.testing.expectEqualStrings(try page.name(&plane_name, ".ir.tif"), frame.infrared.?);
    }
    try discard(gpa, io, r.path, page, true);
    const source = try page.path(gpa, r.path, .rgb);
    defer gpa.free(source);
    try std.Io.Dir.cwd().access(io, source, .{});
    const remaining = try list(gpa, io, r.path);
    defer gpa.free(remaining);
    try std.testing.expectEqual(@as(usize, 0), remaining.len);
    // The source still reserves its ID even after its review metadata has gone.
    const next = try keep(gpa, io, r.path, .{ .scan = rgb, .depth = .sixteen, .dpi = .{ 100, 200 }, .area = page.area });
    try std.testing.expectEqual(page.id + 1, next.id);
    try discard(gpa, io, r.path, next, false);
    const deleted = try next.path(gpa, r.path, .rgb);
    defer gpa.free(deleted);
    try std.testing.expectError(error.FileNotFound, std.Io.Dir.cwd().access(io, deleted, .{}));
    try std.testing.expectError(error.FileNotFound, r.addCaptured(gpa, io, "missing.tif", null, 12, 32, 100, &regions, 0, null));
    try std.testing.expectError(error.BadScanName, r.addCaptured(gpa, io, "../outside.tif", null, 12, 32, 100, &regions, 0, null));
    try std.testing.expectEqual(@as(usize, 2), r.frames.items.len);
}
