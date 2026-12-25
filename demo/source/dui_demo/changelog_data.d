/// Structured in-app changelog highlights for DUI Demo ("What's new").
module dui_demo.changelog_data;

import dui : duiVersion;

struct ChangelogHighlight
{
    string icon; /// "sparkles" | "layers" | "code" | "terminal" | "palette" | "settings"
    string title;
    string body;
    string settingTarget;
    string actionLabel;
}

struct ChangelogRelease
{
    string version_;
    string summary;
    string fullNotesHost;
    string fullNotesUrl;
    immutable(ChangelogHighlight)[] items;
}

static immutable ChangelogRelease[] demoChangelogReleases = [
    ChangelogRelease(
        "0.6.0",
        "First standalone release of DUI Demo — a pure stock showcase of every DUI widget paired with a Craft.js-inspired visual UI builder and live Protobuf/gRPC editor RPC.",
        "GitHub",
        "https://github.com/dlang-supplemental/dui/releases/tag/v0.6.0",
        [
            ChangelogHighlight(
                "layers",
                "Pure stock component showcase",
                "Browse all five DUI widget packages (controls, display, layout, navigation, overlays) plus charts, waveforms, and app-kit shells with zero consumer styling applied.",
                "settings.rendering",
                "Open this setting"
            ),
            ChangelogHighlight(
                "sparkles",
                "Craft-style interactive sandbox builder",
                "Drag or add widgets from the Toolbox into nested canvas containers, reorder layers, inspect live properties, undo/redo, toggle Edit vs Preview, and open existing .dui.kdl, .json, or .d files.",
                "settings.updates",
                "Open this setting"
            ),
            ChangelogHighlight(
                "terminal",
                "Live Protobuf/gRPC editor RPC",
                "Agents and CLI tools can inspect and edit the live in-memory builder tree over pipe://, unix://, grpc://, or mem:// with zero disk round-trips using dui-demo rpc.",
            ),
            ChangelogHighlight(
                "code",
                "Launch chooser and agentic save-prompt control",
                "Choose between Pure Demo and Sandbox Builder at launch. Unsaved new designs prompt to save after 6 edits, or pass --no-save-prompt to silence the dialog in automated sessions.",
            ),
            ChangelogHighlight(
                "palette",
                "2D rendering policy and diagnostics built in",
                "Tune ClearType font smoothing and vector AA live, inspect redacted debug reports, view rotating logs, and check for updates directly in Settings.",
                "settings.logs",
                "Open this setting"
            ),
        ]
    ),
];

string activeChangelogVersion() @safe pure nothrow
{
    return duiVersion;
}
