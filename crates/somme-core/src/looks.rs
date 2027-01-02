//! Looks: the app's colors, glass, corners, text sizes, side panel, icons,
//! background and stickers as one small file. A look can be kept, shared as a file, or made by chatting with the
//! LLM.
//!
//! The model is given the look file and the user's words, and nothing else:
//! no screen, no terminal text, no paths. It is told the names of the
//! stickers and pictures it may use. What it sends back is only ever
//! read as a look. Weak contrast is fixed here, so no look can make the app
//! unreadable.

use std::collections::BTreeMap;

use alacritty_terminal::vte::ansi::Rgb;
use serde::{Deserialize, Deserializer, Serialize, Serializer};
use serde_json::Value;
use somme_ai::llm::{ChatRequest, Effort, Message};

use crate::ai::{self, Clients, Feature, KeyName, SavedKeys};
use crate::services::Services;
use crate::settings::Settings;
use crate::terminal::colors::{self, TerminalTheme};

/// What a look file's name ends in.
pub const FILE_EXT: &str = "sommelook";
/// A look file is a few hundred bytes. More than this is something else.
const FILE_MOST: usize = 64 * 1024;
/// Looks one user may keep.
pub const MOST: usize = 60;
/// Room for a whole look and a sentence. A thinking model spends some first.
const MAX_TOKENS: u32 = 6000;
/// Things said before this one that the model is reminded of.
const KEPT_TURNS: usize = 4;
/// Text must stand this far from what is behind it, as WCAG counts it.
const READS: f64 = 4.5;
/// Enough for the short, bold words on a button. White on a strong pink is
/// 4.4, and black there looks wrong.
const BUTTON: f64 = 4.0;
/// Enough for a cursor or a grey to be seen.
const SEEN: f64 = 3.0;
/// A pattern or a picture this strong always finds room on a background.
const CALM: f32 = 35.;

const RULES: &str = r##"You restyle Somme, a terminal app, by changing its look file. You are given the look as JSON and what the user wants.

Answer with one JSON object and nothing else:
{"say": "<one short plain sentence about what you changed>", "look": {<only the fields you changed>}}
When what is asked is not something a look can do, answer {"say": "<why, in one short plain sentence>"} with no look.

The look file:
- name: a short name for the look, 1 to 3 words. Give a new name when the colors change a lot.
- dark: true for a dark look, false for a light one.
- colors: colors as hex, like "#1a2b3c".
  background: the window. surface: panels and menus. raised: hovered rows and soft buttons. text: main text. muted: second text. border: thin lines. accent: main buttons, links and what is picked. onAccent: text on the accent. red, green, yellow, blue, magenta, cyan: signs for errors, success, warnings and labels.
- terminal: the terminal's own colors. background: the big area terminals fill, most of the window. text, cursor, selection, and ansi: the 16 ANSI colors in order (black, red, green, yellow, blue, magenta, cyan, white, then the 8 bright ones).
- terminalClear: 0 to 70. How much of the window's background shows through terminals. 0, solid, is normal.
- glass: 0 to 100. How see-through panels are. 0 is solid, 50 is normal, 100 is very clear.
- corners: 0 to 200. How round corners are, in percent. 0 is square, 100 is normal, 200 is very round.
- textSize: the app's text size, 12 to 24. 14 is normal.
- terminalTextSize: the terminal's text size, 8 to 32. 12 is normal.
- lineSpacing: the space between terminal lines, 1.0 to 2.0. 1.25 is normal.
- font: the name of a fixed-width font for terminals, like "JetBrains Mono".
- fontEverywhere: true uses that font for the whole app.
- sidebar: the side panel, the narrow bar of icons for the app's places.
  place: "left", "right", "top" or "bottom" of the window. "left" is normal.
  shape: "panel" is a full-length panel, normal. "floating" is a short dock in the middle of its edge, only as long as its icons. "bare" has no panel behind the icons.
  size: "small", "normal" or "large". names: true shows each place's name under its icon.
  picked: how the place in use is marked. "soft" is a soft fill, normal. "accent" is filled with the accent color. "edge" is a small bar at the edge.
  color: the panel's own color as hex, or null for the normal glass.
  iconColors: colors for single icons, by place, like {"terminals": "#ff7ab6"}. Setting a place to null takes its color away.
  iconStickers: stickers drawn in place of single icons, by place, like {"notes": "strawberry"}. null puts the icon back.
  order: the places from first to last, out of "search", "terminals", "ssh", "automations", "notes", "secrets". hide: places not to show, out of "search", "automations", "notes", "secrets", "sync", "account". Colors and stickers work for these places, and for "settings" and "lock".
- icons: every icon in the app. style: "thin", "line" (normal), "bold", "filled" or "duotone", two shades. color: one color for all icons as hex, or null for the normal ones.
- layout: list: "left" or "right", the side the list of tabs is on. spacing: "tight", "normal" or "roomy", the gaps between parts of the window.
- background: what is behind everything in the window.
  colors: none for the window color alone, or 1 to 3 colors that blend from the top left to the bottom right.
  pattern: "none", "dots", "grid", "stripes", "checks", "hearts", "stars", "paws", "flowers", "clouds" or "waves". patternColor: its color as hex, or null for a soft one.
  picture: the name of one of the user's own pictures, or "" for none.
  strength: 0 to 100. How strongly the pattern or the picture shows. 30 is normal.
- stickers: small pictures on the window, as a list. Each one is {"sticker": "<its name>", "x": 0 to 100, "y": 0 to 100, "size": 24 to 400, "tilt": -180 to 180, "move": "still", "float", "wiggle", "bounce" or "spin", "clear": 0 to 80, "behind": true or false}.
  x and y are its place in percent of the window: 0, 0 is the top left corner, 100, 100 the bottom right corner. size is in points; 90 is normal. clear is how see-through it is; 0 is normal. behind: true puts it behind the panels and terminals, where it shows only through what is clear. A sticker always stays whole inside the window: at x 100 its right side touches the window's.
  When you change stickers, give the whole list, with the ones that stay.

Rules:
- Change only what was asked. Leave every other field out of your answer, inside sidebar, colors, terminal and the rest too: what you leave out stays as it is. Only lists are replaced whole.
- Make each change big enough to see. When the user asks for another terminal color, change terminal.background clearly, and the terminal's other colors to fit it. A shade that looks the same as before is not a change.
- When the app's colors change, change the terminal's colors too so they belong together, unless told not to.
- Keep text easy to read: strong contrast between text and what is behind it.
- Use only sticker and picture names from the lists you are given. When the user wants a character or a brand that is not there, use the closest ones and say in "say" that they can add their own picture under Stickers.
- Stickers must not cover what people read: put them at the edges, a few at a time, at most 24, and let only one or two move. The right edge, with y from 14 to 84, is the best place. Keep them off the toolbar at the top, the command line at the bottom, and the side panel. They never get in the way of clicks.
- When asked for a theme, like "pink and cute", use everything together: colors, terminal, icons, side panel, background pattern and a few stickers. Leave the side panel and the list on the side they are on, unless asked.
- A look can't add buttons, change words, or move other parts of the window than the ones above. Say so when asked."##;

/// The names of the app's places that have an icon on the side panel.
const PLACES: [&str; 11] = ["search", "terminals", "ssh", "automations", "notes", "secrets", "sync", "account", "settings", "lock", "update"];
/// The ones whose order may change.
const ORDERED: [&str; 6] = ["search", "terminals", "ssh", "automations", "notes", "secrets"];
/// The ones that may be hidden. The way to Settings always stays.
const HIDEABLE: [&str; 6] = ["search", "automations", "notes", "secrets", "sync", "account"];
/// Stickers one look may have.
const MOST_STICKERS: usize = 24;

// ---------------------------------------------------------------- colors

/// One color. In a look file it is written `#rrggbb`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Hex(pub u32);

const WHITE: Hex = Hex(0xff_ffff);
const BLACK: Hex = Hex(0x00_0000);

impl Hex {
    /// Reads `#rrggbb`, `rrggbb` or `#rgb`.
    pub fn parse(text: &str) -> Option<Self> {
        let text = text.trim();
        let digits = text.strip_prefix('#').unwrap_or(text);
        if !digits.bytes().all(|b| b.is_ascii_hexdigit()) {
            return None;
        }
        match digits.len() {
            6 => u32::from_str_radix(digits, 16).ok().map(Self),
            3 => {
                let wide: String = digits.chars().flat_map(|c| [c, c]).collect();
                u32::from_str_radix(&wide, 16).ok().map(Self)
            }
            _ => None,
        }
    }

    fn parts(self) -> [f64; 3] {
        [f64::from((self.0 >> 16) & 0xff) / 255., f64::from((self.0 >> 8) & 0xff) / 255., f64::from(self.0 & 0xff) / 255.]
    }

    fn of(parts: [f64; 3]) -> Self {
        let byte = |v: f64| (v.clamp(0., 1.) * 255.).round() as u32;
        Self((byte(parts[0]) << 16) | (byte(parts[1]) << 8) | byte(parts[2]))
    }

    fn rgb(self) -> Rgb {
        Rgb { r: (self.0 >> 16) as u8, g: (self.0 >> 8) as u8, b: self.0 as u8 }
    }
}

impl Serialize for Hex {
    fn serialize<S: Serializer>(&self, to: S) -> Result<S::Ok, S::Error> {
        to.serialize_str(&format!("#{:06x}", self.0 & 0xff_ffff))
    }
}

impl<'de> Deserialize<'de> for Hex {
    fn deserialize<D: Deserializer<'de>>(from: D) -> Result<Self, D::Error> {
        let text = String::deserialize(from)?;
        Self::parse(&text).ok_or_else(|| serde::de::Error::custom(format!("{text:?} is not a color like #1a2b3c")))
    }
}

/// How light a color is, 0 to 1, as WCAG counts it.
fn light(color: Hex) -> f64 {
    let ch = |v: f64| if v <= 0.03928 { v / 12.92 } else { ((v + 0.055) / 1.055).powf(2.4) };
    let [r, g, b] = color.parts();
    0.2126 * ch(r) + 0.7152 * ch(g) + 0.0722 * ch(b)
}

/// How far apart two colors are in light: 1 to 21.
pub fn contrast(a: Hex, b: Hex) -> f64 {
    let (la, lb) = (light(a), light(b));
    (la.max(lb) + 0.05) / (la.min(lb) + 0.05)
}

fn mix(a: Hex, b: Hex, t: f64) -> Hex {
    let (a, b) = (a.parts(), b.parts());
    Hex::of([a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t])
}

/// `color` moved toward white or black, just far enough to stand `wanted`
/// from each of `on`. A color that already does is given back as it is.
fn readable(color: Hex, on: &[Hex], wanted: f64) -> Hex {
    let reads = |c: Hex| on.iter().all(|back| contrast(c, *back) >= wanted);
    if reads(color) {
        return color;
    }
    let worst = |ink: Hex| on.iter().map(|back| contrast(ink, *back)).fold(f64::MAX, f64::min);
    let ink = if worst(WHITE) >= worst(BLACK) { WHITE } else { BLACK };
    (1..=20).map(|step| mix(color, ink, f64::from(step) / 20.)).find(|c| reads(*c)).unwrap_or(ink)
}

/// A plain word for a color, like `Blue`.
fn color_word(color: Hex) -> &'static str {
    let [r, g, b] = color.parts();
    let (most, least) = (r.max(g).max(b), r.min(g).min(b));
    let lightness = (most + least) / 2.;
    let spread = most - least;
    let strength = if spread == 0. { 0. } else { spread / (1. - (2. * lightness - 1.).abs()) };
    if strength < 0.14 {
        return if lightness < 0.15 {
            "Black"
        } else if lightness > 0.88 {
            "White"
        } else {
            "Grey"
        };
    }
    let hue = 60.
        * if most == r {
            ((g - b) / spread).rem_euclid(6.)
        } else if most == g {
            (b - r) / spread + 2.
        } else {
            (r - g) / spread + 4.
        };
    match hue {
        h if h < 15. => "Red",
        h if h < 40. => "Orange",
        h if h < 52. => "Amber",
        h if h < 68. => "Yellow",
        h if h < 165. => "Green",
        h if h < 190. => "Teal",
        h if h < 255. => "Blue",
        h if h < 295. => "Purple",
        h if h < 345. => "Pink",
        _ => "Red",
    }
}

// ---------------------------------------------------------------- the file

/// The app's own colors.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Palette {
    /// The window.
    pub background: Hex,
    /// Panels and menus.
    pub surface: Hex,
    /// Hovered rows and soft buttons.
    pub raised: Hex,
    pub text: Hex,
    pub muted: Hex,
    pub border: Hex,
    /// Main buttons, links and what is picked.
    pub accent: Hex,
    pub on_accent: Hex,
    pub red: Hex,
    pub green: Hex,
    pub yellow: Hex,
    pub blue: Hex,
    pub magenta: Hex,
    pub cyan: Hex,
}

impl Default for Palette {
    /// Somme Dark.
    fn default() -> Self {
        Self {
            background: Hex(0x1e_1f22),
            surface: Hex(0x22_2326),
            raised: Hex(0x2b_2d32),
            text: Hex(0xf5_f5f7),
            muted: Hex(0xa8_a8ae),
            border: Hex(0x38_393d),
            accent: Hex(0x0a_6cf0),
            on_accent: Hex(0xff_ffff),
            red: Hex(0xff_8a82),
            green: Hex(0x30_d158),
            yellow: Hex(0xff_b340),
            blue: Hex(0x0a_84ff),
            magenta: Hex(0xbf_5af2),
            cyan: Hex(0x64_d2ff),
        }
    }
}

/// The terminal's own colors. What is left out is made from the palette.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct TerminalColors {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub text: Option<Hex>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub background: Option<Hex>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub cursor: Option<Hex>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub selection: Option<Hex>,
    /// The 16 ANSI colors: black, red, green, yellow, blue, magenta, cyan,
    /// white, then the 8 bright ones.
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub ansi: Vec<Hex>,
}

/// The side panel: the bar of icons for the app's places.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Sidebar {
    pub place: Place,
    pub shape: SidebarShape,
    pub size: SidebarSize,
    /// Each place's name shows under its icon.
    pub names: bool,
    pub picked: Picked,
    /// Its own color. None: glass, as other panels.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub color: Option<Hex>,
    /// Colors of single icons, by place.
    #[serde(skip_serializing_if = "BTreeMap::is_empty")]
    pub icon_colors: BTreeMap<String, Hex>,
    /// Stickers drawn in place of single icons, by place.
    #[serde(skip_serializing_if = "BTreeMap::is_empty")]
    pub icon_stickers: BTreeMap<String, String>,
    /// The places from first to last. Ones left out come after.
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub order: Vec<String>,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub hide: Vec<String>,
}

impl Default for Sidebar {
    fn default() -> Self {
        Self {
            place: Place::Left,
            shape: SidebarShape::Panel,
            size: SidebarSize::Normal,
            names: false,
            picked: Picked::Soft,
            color: None,
            icon_colors: BTreeMap::new(),
            icon_stickers: BTreeMap::new(),
            order: Vec::new(),
            hide: Vec::new(),
        }
    }
}

/// A few words, one of which a field holds.
macro_rules! words {
    ($(#[$doc:meta])* $name:ident { $first:ident, $($rest:ident),+ }) => {
        $(#[$doc])*
        #[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
        #[serde(rename_all = "lowercase")]
        pub enum $name {
            #[default]
            $first,
            $($rest),+
        }
    };
}

words!(
    /// An edge of the window.
    Place { Left, Right, Top, Bottom }
);
words!(SidebarShape { Panel, Floating, Bare });
words!(SidebarSize { Normal, Small, Large });
words!(
    /// How the place in use is marked.
    Picked { Soft, Accent, Edge }
);
words!(IconStyle { Line, Thin, Bold, Filled, Duotone });
words!(ListSide { Left, Right });
words!(Spacing { Normal, Tight, Roomy });
words!(Pattern { None, Dots, Grid, Stripes, Checks, Hearts, Stars, Paws, Flowers, Clouds, Waves });
words!(Move { Still, Float, Wiggle, Bounce, Spin });

/// Every icon in the app.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Icons {
    pub style: IconStyle,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub color: Option<Hex>,
}

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Layout {
    /// The side the list of tabs is on.
    pub list: ListSide,
    pub spacing: Spacing,
}

/// What is behind everything in the window.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Background {
    /// Up to three colors that blend. None: made from the window's color.
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub colors: Vec<Hex>,
    pub pattern: Pattern,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub pattern_color: Option<Hex>,
    /// One of the user's own pictures, by name.
    #[serde(skip_serializing_if = "String::is_empty")]
    pub picture: String,
    /// How strongly the pattern or the picture shows, 0 to 100.
    pub strength: f32,
}

impl Default for Background {
    fn default() -> Self {
        Self { colors: Vec::new(), pattern: Pattern::None, pattern_color: None, picture: String::new(), strength: 30. }
    }
}

/// A small picture on the window.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Sticker {
    /// Its name: one Somme comes with, or a picture the user added.
    pub sticker: String,
    /// Its place, in percent of the room there is.
    pub x: f32,
    pub y: f32,
    pub size: f32,
    pub tilt: f32,
    #[serde(rename = "move")]
    pub motion: Move,
    /// How see-through it is, 0 to 80.
    pub clear: f32,
    /// Behind the panels and terminals.
    pub behind: bool,
}

impl Default for Sticker {
    fn default() -> Self {
        Self { sticker: String::new(), x: 100., y: 100., size: 90., tilt: 0., motion: Move::Still, clear: 0., behind: false }
    }
}

/// One look.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Look {
    pub name: String,
    pub dark: bool,
    pub colors: Palette,
    pub terminal: TerminalColors,
    /// How see-through panels are: 0, solid, to 100. 50 is Somme's own.
    pub glass: f32,
    /// How round corners are, in percent of Somme's own: 0 to 200.
    pub corners: f32,
    /// How much of the window's background shows through terminals.
    pub terminal_clear: f32,
    pub sidebar: Sidebar,
    pub icons: Icons,
    pub layout: Layout,
    pub background: Background,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub stickers: Vec<Sticker>,
    /// The app's text size. Left out: as Settings has it.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub text_size: Option<f32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub terminal_text_size: Option<f32>,
    /// The space between terminal lines.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub line_spacing: Option<f32>,
    /// A fixed-width font, by name.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub font: Option<String>,
    /// That font is used for the whole app.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub font_everywhere: Option<bool>,
    /// How it came to be: `chat` or `file`.
    #[serde(skip_serializing_if = "String::is_empty")]
    pub from: String,
}

impl Default for Look {
    fn default() -> Self {
        Self {
            name: "Somme Dark".to_owned(),
            dark: true,
            colors: Palette::default(),
            terminal: TerminalColors::default(),
            glass: 50.,
            corners: 100.,
            terminal_clear: 0.,
            sidebar: Sidebar::default(),
            icons: Icons::default(),
            layout: Layout::default(),
            background: Background::default(),
            stickers: Vec::new(),
            text_size: None,
            terminal_text_size: None,
            line_spacing: None,
            font: None,
            font_everywhere: None,
            from: String::new(),
        }
    }
}

/// A look made safe to use, and what had to be fixed, in plain words.
/// Numbers are brought into range, the terminal gets every color it needs,
/// and text that would be too faint to read is made stronger.
pub fn tidy(mut look: Look) -> (Look, Vec<String>) {
    let mut notes = Vec::new();
    let name: String = look.name.chars().filter(|c| !c.is_control()).collect();
    look.name = name.trim().chars().take(40).collect::<String>().trim().to_owned();
    if look.name.is_empty() {
        look.name = "My Look".to_owned();
    }
    if !matches!(look.from.as_str(), "chat" | "file") {
        look.from.clear();
    }
    let number = |value: f32, least: f32, most: f32, step: f32| if value.is_finite() { ((value.clamp(least, most)) / step).round() * step } else { least };
    look.glass = if look.glass.is_finite() { number(look.glass, 0., 100., 1.) } else { 50. };
    look.corners = if look.corners.is_finite() { number(look.corners, 0., 200., 1.) } else { 100. };
    look.text_size = look.text_size.map(|size| number(size, 12., 24., 0.5));
    look.terminal_text_size = look.terminal_text_size.map(|size| number(size, 8., 32., 0.5));
    look.line_spacing = look.line_spacing.map(|space| (number(space, 1., 2., 0.05) * 100.).round() / 100.);
    look.terminal_clear = number(look.terminal_clear, 0., 70., 1.);
    look.background.strength = if look.background.strength.is_finite() { number(look.background.strength, 0., 100., 1.) } else { 30. };
    look.background.colors.truncate(3);
    look.background.picture = plain_name(&look.background.picture);
    let bar = &mut look.sidebar;
    bar.icon_colors.retain(|place, _| PLACES.contains(&place.as_str()));
    bar.icon_stickers = std::mem::take(&mut bar.icon_stickers)
        .into_iter()
        .map(|(place, sticker)| (place, plain_name(&sticker)))
        .filter(|(place, sticker)| PLACES.contains(&place.as_str()) && !sticker.is_empty())
        .collect();
    only_known(&mut bar.order, &ORDERED);
    only_known(&mut bar.hide, &HIDEABLE);
    for sticker in &mut look.stickers {
        sticker.sticker = plain_name(&sticker.sticker);
        sticker.x = number(sticker.x, 0., 100., 0.1);
        sticker.y = number(sticker.y, 0., 100., 0.1);
        sticker.size = number(sticker.size, 24., 400., 1.);
        sticker.tilt = number(sticker.tilt, -180., 180., 1.);
        sticker.clear = number(sticker.clear, 0., 80., 1.);
    }
    look.stickers.retain(|sticker| !sticker.sticker.is_empty());
    look.stickers.truncate(MOST_STICKERS);
    look.font = look.font.take().map(|font| font.chars().filter(|c| !c.is_control()).take(80).collect::<String>().trim().to_owned()).filter(|font| !font.is_empty());

    let (mut faint, mut strong) = (false, false);
    let mut fix = |color: &mut Hex, on: &[Hex], wanted: f64| {
        let fixed = readable(*color, on, wanted);
        faint |= fixed != *color;
        *color = fixed;
    };
    let c = &mut look.colors;
    // Whether it is a dark look is read off the window, not taken on trust:
    // much of the app is drawn from this.
    look.dark = contrast(c.background, WHITE) >= contrast(c.background, BLACK);
    let grounds = [c.background, c.surface, c.raised];
    fix(&mut c.text, &grounds, READS);
    fix(&mut c.muted, &grounds[..2], READS);
    fix(&mut c.on_accent, &[c.accent], BUTTON);
    // A main button the same color as the window is no button.
    if contrast(c.accent, c.background) < 1.5 {
        c.accent = readable(c.accent, &[c.background], SEEN);
        c.on_accent = readable(c.on_accent, &[c.accent], BUTTON);
        notes.push("The accent was too close to the background. Somme made it stand out.".to_owned());
    }
    // Names and lists sit right on the window's background. A pattern and a
    // picture lie over its colors, and a picture can be white or black
    // anywhere.
    let ground = &mut look.background;
    let mut over: Vec<(Vec<Hex>, f64)> = Vec::new();
    if !ground.picture.is_empty() {
        over.push((vec![WHITE, BLACK], 0.55));
    }
    if ground.pattern != Pattern::None {
        let plain = if look.dark { WHITE } else { BLACK };
        over.push(ground.pattern_color.map_or((vec![plain], 0.22), |color| (vec![color], 0.5)));
    }
    // Each spot as it is, under the picture, under the pattern and under both.
    let lit = |spots: &[Hex], strength: f32| -> Vec<Hex> {
        over.iter().fold(spots.to_vec(), |mut all, (colors, most)| {
            let part = f64::from(strength) / 100. * most;
            let more: Vec<Hex> = all.iter().flat_map(|under| colors.iter().map(|color| mix(*under, *color, part))).collect();
            all.extend(more);
            all
        })
    };
    let names_read = |spots: &[Hex], strength: f32| lit(spots, strength).iter().all(|back| contrast(c.text, *back) >= READS && contrast(c.muted, *back) >= SEEN);
    // The colors are moved toward the window's own until names on them can
    // be read, with room left for a calm pattern.
    let calm = ground.strength.min(CALM);
    for color in &mut ground.colors {
        if !names_read(&[*color], calm) {
            *color = (1..=20).map(|step| mix(*color, c.background, f64::from(step) / 20.)).find(|back| names_read(&[*back], calm)).unwrap_or(c.background);
            strong = true;
        }
    }
    let spots = if ground.colors.is_empty() { vec![c.background] } else { ground.colors.clone() };
    while ground.strength > 0. && !names_read(&spots, ground.strength) {
        ground.strength = (ground.strength - 1.).max(0.);
        strong = true;
    }
    // All that can be right behind a name, an icon or a see-through terminal.
    let behind = lit(&spots, ground.strength);
    if let Some(color) = &mut look.icons.color {
        fix(color, &[&grounds[..2], &behind].concat(), SEEN);
    }
    // Without a panel the icons sit right on the window.
    let bar = match (look.sidebar.shape, look.sidebar.color) {
        (SidebarShape::Bare, _) => behind.clone(),
        (_, Some(color)) => vec![color],
        (_, None) => [vec![c.surface], behind.clone()].concat(),
    };
    for color in look.sidebar.icon_colors.values_mut() {
        fix(color, &bar, SEEN);
    }

    let t = &mut look.terminal;
    let back = t.background.unwrap_or(c.background);
    let dark = contrast(back, WHITE) >= contrast(back, BLACK);
    let mut text = t.text.unwrap_or(c.text);
    fix(&mut text, &[back], READS);
    // What is behind a see-through terminal mixes into its background. It is
    // only as clear as leaves its text readable on all of that.
    let mixed = |clear: f32| -> Vec<Hex> { std::iter::once(back).chain(behind.iter().map(|under| mix(back, *under, f64::from(clear) / 100.))).collect() };
    let asked = look.terminal_clear;
    while look.terminal_clear > 0. && !mixed(look.terminal_clear).iter().all(|under| contrast(text, *under) >= READS) {
        look.terminal_clear = (look.terminal_clear - 1.).max(0.);
    }
    let solid = look.terminal_clear < asked;
    let backs = mixed(look.terminal_clear);
    let mut cursor = t.cursor.unwrap_or(c.accent);
    fix(&mut cursor, &backs, SEEN);
    let mut selection = t.selection.unwrap_or_else(|| mix(back, c.accent, 0.35));
    // Picked text is still read on what marks it.
    if contrast(text, selection) < SEEN {
        selection = mix(back, text, 0.25);
    }
    if t.ansi.len() != 16 {
        let bright = |color: Hex| mix(color, if dark { WHITE } else { BLACK }, 0.22);
        t.ansi = vec![
            mix(back, text, if dark { 0.12 } else { 0.85 }),
            c.red,
            c.green,
            c.yellow,
            c.blue,
            c.magenta,
            c.cyan,
            mix(text, back, if dark { 0.2 } else { 0.7 }),
            mix(back, text, 0.5),
            bright(c.red),
            bright(c.green),
            bright(c.yellow),
            bright(c.blue),
            bright(c.magenta),
            bright(c.cyan),
            if dark { text } else { mix(text, back, 0.85) },
        ];
    }
    for (ix, color) in t.ansi.iter_mut().enumerate() {
        match ix {
            // The colors programs write with.
            1..=6 | 9..=14 => fix(color, &backs, READS),
            // The grey that comments and hints are written in.
            8 => fix(color, &backs, SEEN),
            // White is text on a dark terminal, black on a light one. The
            // other of the two may sit close to the background.
            7 | 15 if dark => fix(color, &backs, READS),
            0 if !dark => fix(color, &backs, READS),
            _ => {}
        }
    }
    (t.text, t.background, t.cursor, t.selection) = (Some(text), Some(back), Some(cursor), Some(selection));
    if faint {
        notes.push("Some text was too faint to read. Somme made it stronger.".to_owned());
    }
    if strong {
        notes.push("The background was too strong to read on. Somme made it calmer.".to_owned());
    }
    if solid {
        notes.push("The terminal was too see-through to read. Somme made it more solid.".to_owned());
    }
    (look, notes)
}

/// A sticker's or a picture's name: a file's name without its folder, so no
/// look can point anywhere else.
fn plain_name(name: &str) -> String {
    let name: String = name.trim().chars().filter(|c| !c.is_control()).take(80).collect();
    if name.contains(['/', '\\', ':']) || name.starts_with('.') { String::new() } else { name }
}

/// Keeps the known names, each once.
fn only_known(names: &mut Vec<String>, known: &[&str]) {
    let mut seen = Vec::new();
    names.retain(|name| {
        let new = known.contains(&name.as_str()) && !seen.contains(name);
        if new {
            seen.push(name.clone());
        }
        new
    });
}

/// Reads the looks kept in settings. They come from a model, from a file
/// someone sent or from the account, so each is read piece by piece and
/// made safe again: a look that is wrong in one place must never cost the
/// user every other setting, or leave the app unreadable.
pub fn read_kept<'de, D: Deserializer<'de>>(from: D) -> Result<Vec<Look>, D::Error> {
    let Value::Array(items) = Value::deserialize(from)? else { return Ok(Vec::new()) };
    let mut looks: Vec<Look> = Vec::new();
    for item in items.iter().filter(|item| item.is_object()) {
        if looks.len() == MOST {
            break;
        }
        let (mut look, _) = tidy(merged(&Look::default(), item));
        if let Some(from @ ("chat" | "file")) = item.get("from").and_then(Value::as_str) {
            look.from = from.to_owned();
        }
        // A look is found by its name.
        if !looks.iter().any(|kept| kept.name == look.name) {
            looks.push(look);
        }
    }
    Ok(looks)
}

/// `now` with what `patch` names changed. A value that can't be used, like
/// a color that is no color, leaves that one thing as it was.
fn merged(now: &Look, patch: &Value) -> Look {
    let mut look = now.clone();
    let Value::Object(patch) = patch else { return look };
    for (key, value) in patch {
        match value {
            // How a look came to be is not the file's to say.
            _ if key == "from" => {}
            Value::Object(inner) if matches!(key.as_str(), "colors" | "terminal" | "sidebar" | "icons" | "layout" | "background") => {
                for (name, value) in inner {
                    match value {
                        // One place's icon at a time.
                        Value::Object(places) if matches!(name.as_str(), "iconColors" | "iconStickers") => {
                            for (place, value) in places {
                                look = with(&look, &[key, name, place], value);
                            }
                        }
                        _ => look = with(&look, &[key, name], value),
                    }
                }
            }
            // The list is given whole. A sticker that is wrong in one
            // place keeps the rest.
            Value::Array(items) if key == "stickers" => look.stickers = items.iter().take(MOST_STICKERS * 2).filter_map(sticker).collect(),
            _ => look = with(&look, &[key], value),
        }
    }
    look
}

fn sticker(item: &Value) -> Option<Sticker> {
    let mut read = Sticker::default();
    for (key, value) in item.as_object()? {
        if let Some(next) = changed(&read, &[key], value) {
            read = next;
        }
    }
    (!read.sticker.is_empty()).then_some(read)
}

fn with(look: &Look, path: &[&str], value: &Value) -> Look {
    changed(look, path, value).unwrap_or_else(|| look.clone())
}

/// `thing` with the field at `path` set to `value`, if it can hold it. Null
/// takes the field away.
fn changed<T: Serialize + serde::de::DeserializeOwned>(thing: &T, path: &[&str], value: &Value) -> Option<T> {
    let mut json = serde_json::to_value(thing).ok()?;
    let (last, folders) = path.split_last()?;
    let mut at = &mut json;
    for key in folders {
        let Value::Object(fields) = at else { return None };
        at = fields.entry((*key).to_owned()).or_insert_with(|| Value::Object(serde_json::Map::new()));
    }
    let Value::Object(fields) = at else { return None };
    if value.is_null() {
        fields.remove(*last);
    } else {
        fields.insert((*last).to_owned(), value.clone());
    }
    serde_json::from_value(json).ok()
}

/// Reads a look file. Gives the look, made safe, and what was fixed.
pub fn read_file(text: &str) -> Result<(Look, Vec<String>), String> {
    if text.len() > FILE_MOST {
        return Err("This file is too big to be a look.".into());
    }
    let value: Value = serde_json::from_str(text).map_err(|_| "This is not a look file.".to_owned())?;
    if !value.get("colors").is_some_and(Value::is_object) {
        return Err("This is not a look file.".into());
    }
    let (mut look, notes) = tidy(merged(&Look { name: String::new(), ..Look::default() }, &value));
    look.from = "file".to_owned();
    Ok((look, notes))
}

/// A look as the text of its file.
pub fn file_text(look: &Look) -> String {
    let (mut look, _) = tidy(look.clone());
    look.from.clear();
    serde_json::to_string_pretty(&look).unwrap_or_default()
}

/// The terminal colors a look brings, as a scheme terminals can use.
pub fn terminal_theme(look: &Look) -> &'static TerminalTheme {
    let (look, _) = tidy(look.clone());
    let t = &look.terminal;
    let mut ansi = [BLACK.rgb(); 16];
    for (slot, color) in ansi.iter_mut().zip(&t.ansi) {
        *slot = color.rgb();
    }
    let or = |color: Option<Hex>, other: Hex| color.unwrap_or(other).rgb();
    colors::kept(&look.name, or(t.text, look.colors.text), or(t.background, look.colors.background), or(t.cursor, look.colors.accent), or(t.selection, look.colors.raised), ansi)
}

// ---------------------------------------------------------------- what changed

/// One thing a new look changed, for the list under the model's answer.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Change {
    /// Like `Accent`.
    pub what: String,
    /// Like `Blue`. May be empty when the colors say it all.
    pub now: String,
    /// Colors to show beside it, `0xRRGGBB`.
    pub colors: Vec<u32>,
}

/// What differs between two looks, in the words the app shows.
pub fn changes(before: &Look, after: &Look) -> Vec<Change> {
    let mut rows = Vec::new();
    let mut row = |what: &str, now: String, colors: Vec<Hex>| rows.push(Change { what: what.to_owned(), now, colors: colors.into_iter().map(|c| c.0).collect() });
    let (b, a) = (&before.colors, &after.colors);
    if before.name != after.name {
        row("Name", after.name.clone(), vec![]);
    }
    if (b.background, b.surface, b.raised, b.text, b.muted, b.border) != (a.background, a.surface, a.raised, a.text, a.muted, a.border) {
        row("Colors", if after.dark { "Dark" } else { "Light" }.to_owned(), vec![a.background, a.raised, a.text]);
    }
    if (b.accent, b.on_accent) != (a.accent, a.on_accent) {
        row("Accent", color_word(a.accent).to_owned(), vec![a.accent]);
    }
    if (b.red, b.green, b.yellow, b.blue, b.magenta, b.cyan) != (a.red, a.green, a.yellow, a.blue, a.magenta, a.cyan) {
        row("Signs", String::new(), vec![a.red, a.green, a.yellow, a.blue]);
    }
    if before.terminal != after.terminal {
        let t = &after.terminal;
        let ansi = |ix: usize| t.ansi.get(ix).copied();
        row("Terminal", String::new(), [t.background, t.text, ansi(1), ansi(2), ansi(4)].into_iter().flatten().collect());
    }
    if before.glass != after.glass {
        let word = if after.glass == 0. {
            "Solid"
        } else if after.glass > before.glass {
            "More"
        } else {
            "Less"
        };
        row("Glass", word.to_owned(), vec![]);
    }
    if before.corners != after.corners {
        let word = if after.corners == 0. {
            "Square"
        } else if after.corners > before.corners {
            "Softer"
        } else {
            "Sharper"
        };
        row("Corners", word.to_owned(), vec![]);
    }
    if before.terminal_clear != after.terminal_clear {
        row("Terminal", if after.terminal_clear == 0. { "Solid".to_owned() } else { format!("{:.0}% see-through", after.terminal_clear) }, vec![]);
    }
    if before.sidebar != after.sidebar {
        let (b, a) = (&before.sidebar, &after.sidebar);
        let mut said = Vec::new();
        if b.place != a.place {
            said.push(match a.place {
                Place::Left => "Left",
                Place::Right => "Right",
                Place::Top => "Top",
                Place::Bottom => "Bottom",
            });
        }
        if b.shape != a.shape {
            said.push(match a.shape {
                SidebarShape::Panel => "Full panel",
                SidebarShape::Floating => "Floating",
                SidebarShape::Bare => "No panel",
            });
        }
        if b.size != a.size {
            said.push(match a.size {
                SidebarSize::Small => "Small",
                SidebarSize::Normal => "Normal size",
                SidebarSize::Large => "Large",
            });
        }
        if b.names != a.names {
            said.push(if a.names { "With names" } else { "No names" });
        }
        let colors = if b.color != a.color || b.icon_colors != a.icon_colors { a.color.into_iter().chain(a.icon_colors.values().copied()).take(5).collect() } else { vec![] };
        let other = said.is_empty() && colors.is_empty();
        row("Side panel", if other { "Changed".to_owned() } else { said.join(", ") }, colors);
    }
    if before.icons != after.icons {
        let style = match after.icons.style {
            IconStyle::Thin => "Thin",
            IconStyle::Line => "Lines",
            IconStyle::Bold => "Bold",
            IconStyle::Filled => "Filled",
            IconStyle::Duotone => "Two shades",
        };
        row("Icons", style.to_owned(), after.icons.color.into_iter().collect());
    }
    if before.layout.list != after.layout.list {
        row("List of tabs", if after.layout.list == ListSide::Left { "Left" } else { "Right" }.to_owned(), vec![]);
    }
    if before.layout.spacing != after.layout.spacing {
        let word = match after.layout.spacing {
            Spacing::Tight => "Tight",
            Spacing::Normal => "Normal",
            Spacing::Roomy => "Roomy",
        };
        row("Spacing", word.to_owned(), vec![]);
    }
    if before.background != after.background {
        let a = &after.background;
        let word = if !a.picture.is_empty() {
            "Your picture".to_owned()
        } else if a.pattern == Pattern::None {
            if a.colors.is_empty() { "Plain".to_owned() } else { String::new() }
        } else {
            format!("{:?}", a.pattern)
        };
        row("Background", word, a.colors.iter().copied().chain(a.pattern_color).collect());
    }
    if before.stickers != after.stickers {
        let count = after.stickers.len();
        row("Stickers", if count == 0 { "None".to_owned() } else { count.to_string() }, vec![]);
    }
    let size = |size: f32| if size.fract() == 0. { format!("{size:.0}") } else { format!("{size}") };
    if let Some(now) = after.text_size.filter(|now| before.text_size != Some(*now)) {
        row("Text size", size(now), vec![]);
    }
    if let Some(now) = after.terminal_text_size.filter(|now| before.terminal_text_size != Some(*now)) {
        row("Terminal text size", size(now), vec![]);
    }
    if let Some(now) = after.line_spacing.filter(|now| before.line_spacing != Some(*now)) {
        row("Line spacing", format!("{now}"), vec![]);
    }
    if let Some(now) = after.font.as_ref().filter(|now| before.font.as_ref() != Some(*now)) {
        row("Font", now.clone(), vec![]);
    }
    if let Some(now) = after.font_everywhere.filter(|now| before.font_everywhere != Some(*now)) {
        row("Font in the whole app", if now { "On" } else { "Off" }.to_owned(), vec![]);
    }
    rows
}

// ---------------------------------------------------------------- the chat

/// Something said earlier in this chat, and what the model answered.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Turn {
    pub said: String,
    pub reply: String,
}

/// The model's answer.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Reply {
    /// What it says it did, or why it did nothing.
    pub say: String,
    /// The new look, to try. None when nothing changed.
    pub look: Option<Look>,
    pub changes: Vec<Change>,
    /// What Somme had to fix, in plain words.
    pub notes: Vec<String>,
    pub model: String,
}

/// The model that would answer, when looks can be changed by chat here:
/// AI is on and its main model is set up. The key may still be locked.
pub fn ready(settings: &Settings, saved: &SavedKeys) -> Option<String> {
    if !ai::allowed(settings, Feature::Looks) {
        return None;
    }
    let (provider, model) = ai::pick_for(settings, Feature::Looks)?;
    (ai::is_ready(provider, saved) && !model.is_empty()).then_some(model)
}

/// The stickers and pictures a look may use, by name.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Art {
    /// The stickers Somme comes with.
    pub stickers: Vec<String>,
    /// The pictures the user added.
    pub own: Vec<String>,
}

impl Art {
    /// As the model is told them.
    fn said(&self) -> String {
        let names = |names: &[String]| if names.is_empty() { "none".to_owned() } else { names.iter().take(400).cloned().collect::<Vec<_>>().join(", ") };
        format!("Stickers there are: {}.\nThe user's own pictures, for stickers and the background: {}.", names(&self.stickers), names(&self.own))
    }

    /// Takes stickers and pictures out of `look` that `before` did not have
    /// and that there are none of. Gives how many.
    fn only_known(&self, look: &mut Look, before: &Look) -> usize {
        let was = |name: &String| before.stickers.iter().any(|kept| kept.sticker == *name) || before.sidebar.icon_stickers.values().any(|kept| kept == name) || before.background.picture == *name;
        let known = |name: &String| self.stickers.contains(name) || self.own.contains(name) || was(name);
        let count = |look: &Look| look.stickers.len() + look.sidebar.icon_stickers.len() + usize::from(!look.background.picture.is_empty());
        let all = count(look);
        look.stickers.retain(|sticker| known(&sticker.sticker));
        look.sidebar.icon_stickers.retain(|_, sticker| known(sticker));
        if !known(&look.background.picture) {
            look.background.picture.clear();
        }
        all - count(look)
    }
}

/// Asks the model to change `now` as `said` wants. Nothing is saved: the
/// answer is a look to try.
pub async fn chat(services: &Services, settings: &Settings, now: &Look, before: &[Turn], said: &str, art: &Art) -> Result<Reply, String> {
    let said = said.trim();
    if said.is_empty() {
        return Err("Say what to change.".into());
    }
    if !ai::allowed(settings, Feature::Looks) {
        return Err("AI is off. Turn it on in Settings \u{2192} AI.".into());
    }
    let clients = Clients::load(services, settings, Feature::Looks).await;
    let Some(llm) = clients.llm_for(settings, Feature::Looks) else {
        // A saved key that can't be opened: the vault is locked.
        let locked = match ai::pick_for(settings, Feature::Looks) {
            Some((provider, _)) => {
                let name = KeyName::Llm(provider.id.clone());
                ai::has_key(services, &name).await && ai::key(services, &name).await.is_none()
            }
            None => false,
        };
        return Err(if locked { "The AI key is locked. Unlock Somme with your master password first." } else { "No LLM is set up. Add one in Settings \u{2192} AI." }.into());
    };
    let (now, _) = tidy(now.clone());
    let mut messages = vec![Message::system(RULES)];
    for turn in &before[before.len().saturating_sub(KEPT_TURNS)..] {
        messages.push(Message::user(clients.cleaner.clean(&turn.said)));
        messages.push(Message::assistant(serde_json::json!({ "say": turn.reply }).to_string()));
    }
    // The file is given without how it came to be: that is Somme's note.
    let file = serde_json::to_string(&Look { from: String::new(), ..now.clone() }).map_err(|err| err.to_string())?;
    messages.push(Message::user(format!("The look now:\n{file}\n\n{}\n\nWhat I want: {}", clients.cleaner.clean(&art.said()), clients.cleaner.clean(said))));
    let request = ChatRequest { messages, temperature: Some(0.4), max_tokens: Some(MAX_TOKENS), effort: Some(Effort::Low), ..ChatRequest::default() };
    let answer = llm.chat(&request).await.map_err(|err| err.to_string())?;
    let Some((say, patch)) = read_reply(&answer.text) else {
        return Err(if answer.cut_off { "The model ran out of room before it finished. Ask for less at once." } else { "The model's answer could not be read. Try again." }.into());
    };
    let model = llm.model().to_owned();
    let Some(patch) = patch else {
        return Ok(Reply { say: if say.is_empty() { "Nothing changed.".to_owned() } else { say }, model, ..Reply::default() });
    };
    let (mut look, mut notes) = tidy(merged(&now, &patch));
    if art.only_known(&mut look, &now) > 0 {
        notes.push("The model named a sticker Somme does not have. It was left out.".to_owned());
    }
    look.from = "chat".to_owned();
    let changes = changes(&now, &look);
    if changes.is_empty() {
        return Ok(Reply { say: if say.is_empty() { "Nothing changed.".to_owned() } else { say }, model, ..Reply::default() });
    }
    let say = if say.is_empty() { "Done. Look around, then keep it or go back.".to_owned() } else { say };
    Ok(Reply { say, look: Some(look), changes, notes, model })
}

/// What the model said, and the fields of the look it changed. None when
/// the answer is nothing that can be read.
fn read_reply(reply: &str) -> Option<(String, Option<Value>)> {
    let reply = reply.trim();
    let json = reply.find('{').zip(reply.rfind('}')).filter(|(from, to)| from < to).and_then(|(from, to)| serde_json::from_str::<Value>(&reply[from..=to]).ok());
    let Some(value) = json else {
        // Plain words and no file: the model said why not.
        let plain = !reply.is_empty() && !reply.contains('{') && reply.chars().count() <= 400;
        return plain.then(|| (reply.trim_matches('`').trim().to_owned(), None));
    };
    let say = value.get("say").and_then(Value::as_str).unwrap_or_default().trim().to_owned();
    let look = value.get("look").filter(|look| look.as_object().is_some_and(|fields| !fields.is_empty())).cloned();
    // Some models send the look itself, not wrapped.
    let bare = look.is_none() && say.is_empty() && ["colors", "terminal", "glass", "corners", "textSize", "sidebar", "icons", "layout", "background", "stickers"].iter().any(|key| value.get(key).is_some());
    if look.is_none() && say.is_empty() && !bare {
        return None;
    }
    Some((say, if bare { Some(value) } else { look }))
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn hex(text: &str) -> Hex {
        Hex::parse(text).expect("a color")
    }

    #[test]
    fn a_broken_look_never_costs_the_other_settings() {
        // A number too big to hold, a color that is no color, wrong kinds
        // of things, a look that says it is dark and is not.
        let raw = json!({
            "fontSize": 17,
            "looks": [
                { "name": "Huge", "glass": 1e39, "corners": -1e39, "textSize": 1e39 },
                { "name": "Bad color", "colors": { "background": "not a color", "accent": 12 }, "terminal": { "ansi": ["#fff", 3] } },
                { "name": "Wrong kinds", "dark": "yes", "glass": "a lot", "colors": [1, 2], "terminal": "green", "font": 7 },
                { "name": "Says dark", "dark": true, "from": "chat", "colors": { "background": "#ffffff", "surface": "#ffffff", "raised": "#ffffff", "text": "#fefefe", "muted": "#fdfdfd" } },
                { "name": "Says dark", "glass": 10 },
                "not a look",
                null,
                7
            ]
        });
        let settings: Settings = serde_json::from_value(raw).expect("the settings are still read");
        assert_eq!(settings.font_size, 17.0, "the other settings are kept");
        let names: Vec<&str> = settings.looks.iter().map(|look| look.name.as_str()).collect();
        assert_eq!(names, ["Huge", "Bad color", "Wrong kinds", "Says dark"]);
        let huge = &settings.looks[0];
        // A number that can't be held is passed over, like any bad value.
        assert_eq!((huge.glass, huge.corners, huge.text_size), (50., 100., None));
        assert_eq!(settings.looks[1].colors.background, Look::default().colors.background);
        assert_eq!(settings.looks[1].terminal.ansi.len(), 16);
        let white = &settings.looks[3];
        assert!(!white.dark, "whether it is dark is read off the window");
        assert_eq!(white.from, "chat");
        assert!(contrast(white.colors.text, white.colors.background) >= READS);
        // What is saved is read back the same, so nothing flaps and
        // nothing is ever written that can't be read.
        let looks = serde_json::to_string(&settings.looks).expect("looks can be written");
        assert!(!looks.contains("null"), "{looks}");
        let saved = serde_json::to_string(&settings).expect("it can be written");
        let again: Settings = serde_json::from_str(&saved).expect("and read again");
        assert_eq!(again.looks, settings.looks);

        // No more looks than the most, however many arrive.
        let many: Vec<Value> = (0..MOST + 20).map(|n| json!({ "name": format!("Look {n}") })).collect();
        let settings: Settings = serde_json::from_value(json!({ "looks": many })).expect("read");
        assert_eq!(settings.looks.len(), MOST);
        // And something that is no list is no looks.
        let settings: Settings = serde_json::from_value(json!({ "looks": "x", "fontSize": 15 })).expect("read");
        assert!(settings.looks.is_empty());
        assert_eq!(settings.font_size, 15.0);
    }

    #[test]
    fn colors_are_read_as_people_write_them() {
        assert_eq!(Hex::parse("#1A2b3c"), Some(Hex(0x1a_2b3c)));
        assert_eq!(Hex::parse("1a2b3c"), Some(Hex(0x1a_2b3c)));
        assert_eq!(Hex::parse(" #fa0 "), Some(Hex(0xff_aa00)));
        for bad in ["", "#12345", "blue", "#12345g", "rgb(1,2,3)", "#1a2b3c4d"] {
            assert_eq!(Hex::parse(bad), None, "{bad}");
        }
        assert_eq!(serde_json::to_string(&Hex(0x0a_6cf0)).unwrap(), "\"#0a6cf0\"");
    }

    #[test]
    fn a_look_file_reads_back_as_it_was_written() {
        let (look, notes) = tidy(Look { name: "Paper Night".into(), glass: 70., text_size: Some(15.), ..Look::default() });
        assert!(notes.is_empty(), "{notes:?}");
        let (back, notes) = read_file(&file_text(&look)).expect("a look file");
        assert!(notes.is_empty(), "{notes:?}");
        assert_eq!(back, Look { from: "file".into(), ..look });
        // The terminal got every color it needs.
        assert_eq!(back.terminal.ansi.len(), 16);
        assert!(back.terminal.text.is_some() && back.terminal.background.is_some());

        assert_eq!(read_file("hello").unwrap_err(), "This is not a look file.");
        assert_eq!(read_file("{\"name\": \"x\"}").unwrap_err(), "This is not a look file.");
        assert_eq!(read_file(&"x".repeat(FILE_MOST + 1)).unwrap_err(), "This file is too big to be a look.");
    }

    #[test]
    fn text_too_faint_to_read_is_made_stronger() {
        let mut look = Look::default();
        look.colors.background = hex("#202020");
        look.colors.surface = hex("#242424");
        look.colors.raised = hex("#2a2a2a");
        look.colors.text = hex("#3a3a3a");
        look.colors.muted = hex("#303030");
        look.colors.accent = hex("#f0d000");
        look.colors.on_accent = hex("#ffffff");
        look.terminal.background = Some(hex("#101010"));
        look.terminal.text = Some(hex("#181818"));
        look.terminal.ansi = vec![hex("#111111"); 16];
        let (fixed, notes) = tidy(look);
        assert_eq!(notes, ["Some text was too faint to read. Somme made it stronger."]);
        let c = &fixed.colors;
        for ground in [c.background, c.surface, c.raised] {
            assert!(contrast(c.text, ground) >= READS);
        }
        assert!(contrast(c.muted, c.background) >= READS);
        assert!(contrast(c.on_accent, c.accent) >= READS, "words on a yellow button are dark");
        let t = &fixed.terminal;
        let back = t.background.unwrap();
        assert!(contrast(t.text.unwrap(), back) >= READS);
        for ix in [1, 2, 3, 4, 5, 6, 7, 9, 10, 11, 12, 13, 14, 15] {
            assert!(contrast(t.ansi[ix], back) >= READS, "ansi {ix}");
        }
        assert!(contrast(t.ansi[8], back) >= SEEN);
        // Black may stay black on a dark terminal.
        assert_eq!(t.ansi[0], hex("#111111"));
    }

    #[test]
    fn a_look_says_dark_or_light_by_its_window() {
        let mut look = Look { dark: true, ..Look::default() };
        look.colors.background = hex("#fafafa");
        look.colors.surface = hex("#f0f0f0");
        look.colors.raised = hex("#e6e6e6");
        let (fixed, _) = tidy(look);
        assert!(!fixed.dark);
        // White text on a white window was turned dark.
        assert!(contrast(fixed.colors.text, fixed.colors.background) >= READS);
        // An accent the color of the window is moved off it.
        let mut look = Look::default();
        look.colors.accent = look.colors.background;
        let (fixed, notes) = tidy(look);
        assert!(contrast(fixed.colors.accent, fixed.colors.background) >= SEEN);
        assert_eq!(notes, ["The accent was too close to the background. Somme made it stand out."]);
    }

    #[test]
    fn numbers_and_names_are_brought_into_range() {
        let look = Look {
            name: "  A very long name that goes on and on and on and on  \n".into(),
            glass: 400.,
            corners: -3.,
            text_size: Some(99.),
            terminal_text_size: Some(1.),
            line_spacing: Some(1.333),
            font: Some("   ".into()),
            from: "the moon".into(),
            ..Look::default()
        };
        let (look, _) = tidy(look);
        assert_eq!(look.name.chars().count(), 40);
        assert_eq!((look.glass, look.corners), (100., 0.));
        assert_eq!((look.text_size, look.terminal_text_size, look.line_spacing), (Some(24.), Some(8.), Some(1.35)));
        assert_eq!((look.font, look.from.as_str()), (None, ""));
        assert_eq!(tidy(Look { name: String::new(), ..Look::default() }).0.name, "My Look");
    }

    #[test]
    fn an_answer_changes_only_what_it_names() {
        let (now, _) = tidy(Look::default());
        let patch = json!({
            "name": "Ember",
            "colors": { "accent": "#ff8800", "text": "bright", "muted": 7 },
            "terminal": { "cursor": "#ff8800", "ansi": ["#000000"] },
            "glass": 80,
            "corners": "round",
            "textSize": 15.5,
            "from": "file",
            "layout": { "tabs": "top" },
        });
        let look = merged(&now, &patch);
        assert_eq!(look.name, "Ember");
        assert_eq!(look.colors.accent, hex("#ff8800"));
        // What could not be read stays as it was.
        assert_eq!((look.colors.text, look.colors.muted), (now.colors.text, now.colors.muted));
        assert_eq!(look.terminal.cursor, Some(hex("#ff8800")));
        assert_eq!((look.glass, look.corners, look.text_size), (80., now.corners, Some(15.5)));
        assert_eq!(look.from, now.from);
        // Sixteen colors or none: one alone is made into a full set again.
        assert_eq!(tidy(look).0.terminal.ansi.len(), 16);
    }

    #[test]
    fn an_answer_is_read_however_the_model_wraps_it() {
        let (say, look) = read_reply("{\"say\": \"Warmer now.\", \"look\": {\"glass\": 70}}").unwrap();
        assert_eq!((say.as_str(), look), ("Warmer now.", Some(json!({ "glass": 70 }))));
        let (say, look) = read_reply("Here it is:\n```json\n{\"say\": \"Done.\", \"look\": {\"corners\": 0}}\n```").unwrap();
        assert_eq!((say.as_str(), look), ("Done.", Some(json!({ "corners": 0 }))));
        // No look: the model said why.
        assert_eq!(read_reply("{\"say\": \"A look can't move the tabs.\"}").unwrap(), ("A look can't move the tabs.".into(), None));
        assert_eq!(read_reply("A look can't move the tabs.").unwrap(), ("A look can't move the tabs.".into(), None));
        // The look itself, not wrapped.
        let (say, look) = read_reply("{\"glass\": 10, \"colors\": {\"accent\": \"#ff0000\"}}").unwrap();
        assert!(say.is_empty() && look.is_some());
        for nothing in ["", "{}", "{\"look\": {}}", "{\"say\": \"cut off"] {
            assert_eq!(read_reply(nothing), None, "{nothing}");
        }
    }

    #[test]
    fn what_changed_is_said_in_plain_words() {
        let (before, _) = tidy(Look::default());
        assert!(changes(&before, &before).is_empty());
        let mut after = before.clone();
        after.name = "Ember".into();
        after.colors.accent = hex("#e0913a");
        after.glass = 0.;
        after.corners = 140.;
        after.text_size = Some(15.);
        after.font = Some("Menlo".into());
        let rows: Vec<(String, String)> = changes(&before, &after).into_iter().map(|row| (row.what, row.now)).collect();
        let want = [("Name", "Ember"), ("Accent", "Orange"), ("Glass", "Solid"), ("Corners", "Softer"), ("Text size", "15"), ("Font", "Menlo")];
        assert_eq!(rows, want.map(|(what, now)| (what.to_owned(), now.to_owned())));
        for (color, word) in [("#0a6cf0", "Blue"), ("#30d158", "Green"), ("#ff3b30", "Red"), ("#bf5af2", "Purple"), ("#8e8e93", "Grey"), ("#ffffff", "White"), ("#000000", "Black"), ("#ffd60a", "Amber")] {
            assert_eq!(color_word(hex(color)), word, "{color}");
        }
    }

    #[test]
    fn a_look_brings_its_terminal_colors() {
        let mut look = Look { name: "Ember".into(), ..Look::default() };
        look.terminal.background = Some(hex("#1a1612"));
        let theme = terminal_theme(&look);
        assert_eq!((theme.name, colors::pack(theme.background)), ("Ember", 0x1a_1612));
        // The same look gives the same scheme: nothing is made twice.
        assert!(std::ptr::eq(theme, terminal_theme(&look)));
        look.terminal.background = Some(hex("#000000"));
        assert_eq!(colors::pack(terminal_theme(&look).background), 0);
    }

    #[test]
    fn the_side_panel_icons_and_layout_change_piece_by_piece() {
        let (now, _) = tidy(Look::default());
        let patch = json!({
            "sidebar": { "place": "bottom", "shape": "floating", "size": "huge", "names": true, "color": "#ffd6e7",
                "iconColors": { "terminals": "#ff2e88", "nowhere": "#ffffff", "notes": "pink" },
                "iconStickers": { "notes": "strawberry", "ssh": "../../secret" },
                "order": ["notes", "terminals", "notes", "moon"], "hide": ["settings", "secrets"] },
            "icons": { "style": "filled", "color": "#ff7ab6" },
            "layout": { "list": "right", "spacing": "roomy" },
            "terminalClear": 400,
        });
        let (look, _) = tidy(merged(&now, &patch));
        let bar = &look.sidebar;
        assert_eq!((bar.place, bar.shape, bar.size, bar.names), (Place::Bottom, SidebarShape::Floating, SidebarSize::Normal, true));
        assert_eq!(bar.icon_colors.keys().collect::<Vec<_>>(), ["terminals"]);
        assert!(contrast(bar.icon_colors["terminals"], bar.color.unwrap()) >= SEEN, "an icon is seen on the panel's own color");
        assert_eq!(bar.icon_stickers.iter().map(|(place, name)| (place.as_str(), name.as_str())).collect::<Vec<_>>(), [("notes", "strawberry")]);
        assert_eq!(bar.order, ["notes", "terminals"]);
        assert_eq!(bar.hide, ["secrets"], "the way to Settings always stays");
        assert_eq!((look.icons.style, look.layout.list, look.layout.spacing), (IconStyle::Filled, ListSide::Right, Spacing::Roomy));
        assert_eq!(look.terminal_clear, 70.);
        // The next answer changes one thing and leaves the rest. Null puts
        // a color back.
        let patch = json!({ "sidebar": { "place": "left", "color": null, "iconStickers": { "notes": null, "ssh": "kitty" } }, "icons": { "color": null } });
        let (next, _) = tidy(merged(&look, &patch));
        assert_eq!((next.sidebar.place, next.sidebar.shape, next.sidebar.color, next.icons.color), (Place::Left, SidebarShape::Floating, None, None));
        assert_eq!(next.sidebar.icon_stickers.iter().map(|(place, name)| (place.as_str(), name.as_str())).collect::<Vec<_>>(), [("ssh", "kitty")]);
        assert_eq!(next.icons.style, IconStyle::Filled);
        // And it goes to a file and back whole.
        assert_eq!(read_file(&file_text(&next)).unwrap().0, Look { from: "file".into(), ..next });
    }

    #[test]
    fn stickers_are_read_one_by_one() {
        let patch = json!({ "stickers": [
            { "sticker": "kitty", "x": 140, "y": -3, "size": 9000, "tilt": 12, "move": "wiggle", "behind": true },
            { "sticker": "ribbon", "x": "left", "move": "fly" },
            { "x": 5 },
            { "sticker": "/etc/passwd" },
            { "sticker": "C:\\x.png" },
            7
        ] });
        let (look, _) = tidy(merged(&Look::default(), &patch));
        assert_eq!(look.stickers.len(), 2);
        assert_eq!(look.stickers[0], Sticker { sticker: "kitty".into(), x: 100., y: 0., size: 400., tilt: 12., motion: Move::Wiggle, clear: 0., behind: true });
        assert_eq!(look.stickers[1], Sticker { sticker: "ribbon".into(), ..Sticker::default() });
        let many: Vec<Value> = (0..60).map(|_| json!({ "sticker": "star" })).collect();
        assert_eq!(tidy(merged(&look, &json!({ "stickers": many }))).0.stickers.len(), MOST_STICKERS);
        assert!(merged(&look, &json!({ "stickers": [] })).stickers.is_empty());

        // A sticker there is none of is left out, but one that was there,
        // from another computer, stays.
        let art = Art { stickers: vec!["star".into()], own: vec!["me".into()] };
        let mut next = look.clone();
        next.stickers.extend(["star", "me", "hello"].map(|name| Sticker { sticker: name.into(), ..Sticker::default() }));
        next.background.picture = "beach".into();
        assert_eq!(art.only_known(&mut next, &look), 2);
        assert_eq!(next.stickers.iter().map(|one| one.sticker.as_str()).collect::<Vec<_>>(), ["kitty", "ribbon", "star", "me"]);
        assert!(next.background.picture.is_empty());
    }

    #[test]
    fn a_background_never_hides_the_names_on_it() {
        let patch = json!({ "background": { "colors": ["#ffffff", "#ff66aa", "#101010", "#123456"], "pattern": "hearts", "strength": 250 } });
        let (look, notes) = tidy(merged(&Look::default(), &patch));
        assert_eq!(look.background.colors.len(), 3);
        for color in &look.background.colors {
            assert!(contrast(look.colors.text, *color) >= READS && contrast(look.colors.muted, *color) >= SEEN, "{color:?}");
        }
        assert_eq!(look.background.pattern, Pattern::Hearts);
        assert!(look.background.strength >= CALM, "the hearts are still seen: {}", look.background.strength);
        assert_eq!(notes, ["The background was too strong to read on. Somme made it calmer."]);
        let words: Vec<(String, String)> = changes(&Look::default(), &look).into_iter().map(|row| (row.what, row.now)).collect();
        assert!(words.contains(&("Background".into(), "Hearts".into())), "{words:?}");
    }

    #[test]
    fn a_pattern_or_a_picture_leaves_names_readable() {
        // White squares on a dark window, as strong as they go.
        let patch = json!({ "background": { "pattern": "checks", "patternColor": "#ffffff", "strength": 100 } });
        let (look, notes) = tidy(merged(&Look::default(), &patch));
        let c = &look.colors;
        assert!(look.background.strength > 10. && look.background.strength < 100., "{}", look.background.strength);
        let square = mix(c.background, WHITE, f64::from(look.background.strength) / 100. * 0.5);
        assert!(contrast(c.text, square) >= READS && contrast(c.muted, square) >= SEEN);
        assert_eq!(notes, ["The background was too strong to read on. Somme made it calmer."]);
        // A picture can be white anywhere.
        let (look, _) = tidy(merged(&Look::default(), &json!({ "background": { "picture": "beach", "strength": 100 } })));
        let bright = mix(look.colors.background, WHITE, f64::from(look.background.strength) / 100. * 0.55);
        assert!(look.background.strength > 10. && contrast(look.colors.muted, bright) >= SEEN);
        // A calm one stays as it was asked for.
        let (look, notes) = tidy(merged(&Look::default(), &json!({ "background": { "pattern": "hearts", "strength": 60 } })));
        assert!(look.background.strength == 60. && notes.is_empty());
    }

    #[test]
    fn a_see_through_terminal_can_be_read() {
        // A dark terminal on a white window.
        let patch = json!({
            "colors": { "background": "#ffffff", "surface": "#f6f6f8", "raised": "#ffffff", "text": "#1d1d1f", "muted": "#5f5f66" },
            "terminal": { "background": "#1e1f22", "text": "#f5f5f7" },
            "terminalClear": 70
        });
        let (look, notes) = tidy(merged(&Look::default(), &patch));
        assert!(look.terminal_clear > 0. && look.terminal_clear < 50., "{}", look.terminal_clear);
        let under = mix(hex("#1e1f22"), WHITE, f64::from(look.terminal_clear) / 100.);
        assert!(contrast(look.terminal.text.unwrap(), under) >= READS);
        for ix in [1, 2, 3, 4, 5, 6, 7, 9, 10, 11, 12, 13, 14, 15] {
            assert!(contrast(look.terminal.ansi[ix], under) >= READS, "ansi {ix}");
        }
        assert!(notes.contains(&"The terminal was too see-through to read. Somme made it more solid.".to_owned()), "{notes:?}");
        // On a dark window it can be as clear as asked.
        let (look, notes) = tidy(merged(&Look::default(), &json!({ "terminalClear": 60 })));
        assert!(look.terminal_clear == 60. && notes.is_empty(), "{} {notes:?}", look.terminal_clear);
    }

    #[test]
    fn icons_without_a_panel_are_seen_on_the_window() {
        let patch = json!({
            "colors": { "background": "#949494", "surface": "#ffffff", "raised": "#ffffff", "text": "#000000", "muted": "#111111" },
            "sidebar": { "shape": "bare", "iconColors": { "settings": "#949494" } }
        });
        let (look, _) = tidy(merged(&Look::default(), &patch));
        assert!(contrast(look.sidebar.icon_colors["settings"], look.colors.background) >= SEEN);
    }

    #[test]
    fn a_look_from_an_older_somme_is_as_it_was() {
        let old = json!([{ "name": "Warm Clay", "dark": true, "colors": { "accent": "#d97757" }, "glass": 75.0, "corners": 100.0, "from": "chat" }]);
        let settings: Settings = serde_json::from_value(json!({ "looks": old })).expect("read");
        let look = &settings.looks[0];
        assert_eq!((look.sidebar.clone(), look.icons.clone(), look.layout.clone(), look.background.clone()), Default::default());
        assert!(look.stickers.is_empty() && look.terminal_clear == 0.);
    }
}
