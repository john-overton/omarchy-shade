# Omarchy Shade

Picture controls for the whole screen, from the [Omarchy](https://omarchy.org/) bar: brightness, contrast, saturation, gamma, warmth, tint and red, green, blue gains, with presets and a daily schedule that fades between them.

It works on any monitor, with no DDC or driver support needed, because the adjustments are a Hyprland screen shader rather than a monitor setting.

## Install

```bash
omarchy plugin add https://github.com/john-overton/omarchy-shade --enable
```

It needs Omarchy with Hyprland on the Lua config (`hyprctl eval` is how the shader is set).

## Using it

Click the half-shaded circle in the bar.

- **Picture**: brightness, contrast, saturation, gamma, warmth.
- **Color**: tint (green to magenta) and separate red, green and blue gains.
- **Presets**: *Add preset* saves the current sliders under a name. Click a preset to apply it; the buttons on its row overwrite it with the current sliders, rename it, or delete it (click twice).
  *At startup* chooses the preset loaded when you log in, or *Last used* to keep the picture as it was left. While the schedule is on, the schedule's current preset is loaded instead.
- **Schedule**: up to three start times, each with a preset, and a transition of 0 to 120 seconds or minutes. The fade begins at the start time.

The picture follows a slider as you drag it. Double-click or right-click a slider to put it back to normal. The button beside the title resets everything, and the switch (or a right-click on the bar icon) turns the adjustments off and on for a before/after comparison. Click a section title to fold it away.

Names and start times are typed into Omarchy's own input prompt, since a bar popup is not given the keyboard. Times can be written as `20:30`, `2030` or `8:30pm`; scrolling over a time moves it five minutes.

### How the schedule behaves

- A start time that passed while the machine was off or asleep is applied when it is back.
- A change made by hand stays until the next start time.
- Switching the schedule on, or editing it, does not change the picture on the spot.

## Scripting

The widget registers the `picture` IPC target, for keybindings and scripts:

```bash
omarchy-shell picture toggle                 # adjustments off / on
omarchy-shell picture reset                  # every slider back to normal
omarchy-shell picture adjust contrast 1.15   # brightness|contrast|saturation|gamma|warmth|tint|red|green|blue
omarchy-shell picture preset "Night"         # apply a preset
omarchy-shell picture savePreset "Night"     # save the current sliders under a name
omarchy-shell picture deletePreset "Night"
omarchy-shell picture presets                # list them
omarchy-shell picture defaultPreset "Daytime" # preset loaded at login; "none" keeps the last used picture
omarchy-shell picture schedule on            # or off
omarchy-shell picture show                   # open the popup; hide closes it
```

Gains are around `1.0` (0.5 to 1.5; saturation 0 to 2). Warmth and tint run from `-1` to `1` around `0`.

## Good to know

- It applies to every monitor at once, not per window or per display.
- Screenshots and screen recordings show the unadjusted picture.
- Brightness above 100% can only push pixels toward white; it cannot raise the backlight.
- With every slider at normal, or the switch off, no shader is loaded at all.
- If you set `decoration.screen_shader` yourself in your Hyprland config, this widget replaces it while any adjustment is active.

## How it works

Hyprland takes no shader parameters, so `picture-apply` writes the numbers into a small generated GLSL file under `~/.local/state/omarchy-picture/` and points `decoration.screen_shader` at it. Hyprland drops the shader on every config reload, so the widget puts it back when one is announced. Settings, presets and the schedule live in the widget's entry in `~/.config/omarchy/shell.json`.

## Development

Edit in a checkout, then run `dev/sync` to copy it into `~/.config/omarchy/plugins/` and `omarchy restart shell` to load it.

## License

MIT
