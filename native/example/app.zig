//! A small app that knows nothing of the platform it runs on: the same
//! `init` would be exported to the JS runtime in a web build.

const Vapor = @import("vapor");
const Theme = @import("theme");

const Box = Vapor.Box;
const Row = Vapor.Row;
const Stack = Vapor.Stack;
const Text = Vapor.Text;
const TextFmt = Vapor.TextFmt;
const Heading = Vapor.Heading;
const Button = Vapor.Button;
const Link = Vapor.Link;
const TextField = Vapor.TextField;

pub fn init() void {
    Vapor.init(.{});
    Vapor.setGlobalStyleVariables(.{ .themes = &.{
        .{ .name = "light", .theme = Theme.Light, .default = true },
        .{ .name = "dark", .theme = Theme.Dark },
    } });
    count = 0;
    items = .init(Vapor.arena(.persist));
    draft = "";
    Vapor.registerLayout("/", layout, .{}) catch unreachable;
    Vapor.Page(.{ .route = "/" }, counterPage, null);
    Vapor.Page(.{ .route = "/list" }, listPage, null);
}

fn layout(page: Vapor.PageFn) void {
    Row().id("app").width(.percent(100)).height(.percent(100)).background(.palette(.background)).children({
        Stack().id("sidebar").width(.px(180)).height(.percent(100)).padding(.all(16)).spacing(4).layout(.top_left)
            .border(.right(1, .palette(.border))).children({
            Text("VAPOR").id("brand").font(13, 700, .palette(.accent)).fontFamily("monospace").end();
            navLink("nav-counter", "/", "Counter");
            navLink("nav-list", "/list", "List");
            Box().height(.grow).children({});
            Button(Vapor.lib.toggleTheme, .{}).id("theme").padding(.xy(10, 6)).border(.round(.palette(.border), .all(6))).pointer().children({
                Text("Switch theme").font(13, 500, null).end();
            });
        });
        Stack().id("page").width(.grow).height(.percent(100)).padding(.all(32)).spacing(20).layout(.top_left).children({
            page();
        });
    });
}

fn navLink(id: []const u8, url: []const u8, label: []const u8) void {
    Link(.{ .url = url }).id(id).width(.percent(100)).padding(.xy(10, 6)).border(.{ .radius = .all(6) })
        .hover(.{ .background = .palette(.border) }).children({
        Text(label).font(14, 500, null).end();
    });
}

pub var count: i32 = 0;

fn add(by: i32) void {
    count += by;
}

fn counterPage() void {
    Heading(1, "Counter").id("title").end();
    Row().id("counter").spacing(16).layout(.left_center).padding(.all(20))
        .background(.palette(.card)).border(.round(.palette(.border), .all(12))).children({
        stepButton("minus", "−", -1);
        Box().width(.px(80)).layout(.center).children({
            Text(count).id("count").font(32, 600, null).fontFamily("monospace").end();
        });
        stepButton("plus", "+", 1);
    });
    if (count >= 3) Text("That is plenty.").id("plenty").font(14, 400, .palette(.accent)).end();
    Text("Every element here is an NSView. Vapor builds and compares the tree as it does for the DOM; a flexbox engine in Zig places it, and this paragraph wraps to the window.")
        .id("about").font(14, 400, .palette(.muted)).maxWidth(.px(420)).end();
}

fn stepButton(id: []const u8, label: []const u8, by: i32) void {
    Button(add, .{by}).id(id).width(.px(44)).height(.px(44)).layout(.center).background(.palette(.accent))
        .border(.{ .radius = .all(22) }).pointer().children({
        Text(label).font(22, 600, .white).end();
    });
}

pub var items: Vapor.Array([]const u8) = undefined;
pub var draft: []const u8 = "";

fn addItem() void {
    if (draft.len == 0) return;
    // `.bind` owns the memory behind `draft`, so the list keeps a copy.
    items.append(Vapor.persist.dupe(draft)) catch return;
    draft = "";
}

fn submitItem(_: *Vapor.Event) void {
    addItem();
}

fn removeItem(index: usize) void {
    Vapor.persist.free(items.orderedRemove(index));
}

fn listPage() void {
    Heading(1, "List").id("title").end();
    Vapor.Form(submitItem, .{}).width(.percent(100)).layout(.left_center).direction(.row).spacing(8).children({
        TextField(.string).id("draft").placeholder("Something to remember").bind(&draft)
            .width(.px(280)).padding(.xy(12, 8)).background(.palette(.card)).border(.round(.palette(.border), .all(8))).font(14, 400, null).end();
        Button(addItem, .{}).id("add").padding(.xy(14, 8)).background(.palette(.accent)).border(.{ .radius = .all(8) }).pointer().children({
            Text("Add").font(14, 600, .white).end();
        });
    });
    Stack().id("items").width(.percent(100)).height(.grow).scroll(.scrollY()).spacing(8).children({
        for (items.items, 0..) |item, i| {
            Row().id(Vapor.fmtln("item-{d}", .{i})).width(.percent(100)).layout(.x_between_center).padding(.xy(14, 10))
                .background(.palette(.card)).border(.round(.palette(.border), .all(8))).children({
                Text(item).id(Vapor.fmtln("item-text-{d}", .{i})).font(14, 400, null).ellipsis(.dot).end();
                Button(removeItem, .{i}).id(Vapor.fmtln("remove-{d}", .{i})).pointer().children({
                    Text("Remove").font(13, 500, .palette(.muted)).end();
                });
            });
        }
    });
}
