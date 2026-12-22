# Aurora Glass

An Omarchy shell plugin that puts a slab of frosted ice behind the bar, with the northern lights drifting inside it, in the current theme's own colors.

![Aurora Glass behind the Omarchy bar](preview.png)

A close-up of the whole bar, at twice its size, in two halves:

![Aurora Glass close-up](screenshot.png)

The plugin draws the glass in a window of its own, underneath the bar. The bar stays Omarchy's own, with all its widgets. Its colors come from the active theme's `colors.toml` (green, cyan, blue and magenta), so it changes with the theme. It looks best with [Aurora Veil](https://github.com/elazarza/omarchy-aurora-veil-theme).

## Install

```sh
omarchy plugin add https://github.com/elazarza/omarchy-aurora-glass --enable
omarchy bar background none
```

The bar needs a clear background (`none`) for the glass to show through. `glassy` works too, and blurs the aurora with the bar.

## Remove

```sh
omarchy plugin remove elazarza.aurora-glass
```

That removes the plugin and its entry on the bar. To put the bar's background back, run `omarchy bar background` with `glassy` or `opaque`. The plugin changes nothing else in your configuration.

## Settings

By default, the aurora moves only while the pointer is on the bar. The rest of the time it stands still and uses no GPU.

```sh
omarchy bar set elazarza.aurora-glass motion '"always"'   # or "hover" (default), "still"
omarchy bar set elazarza.aurora-glass strength 0.5        # 0 to 1, default 0.7
```

The aurora stands still when animations are turned off (`omarchy toggle animations`). It works with the bar on any edge.

## How it works

Every layer is painted once, and again only when the size or theme changes. The aurora veils are painted twice the bar's length, with a pattern that repeats after one length. Moving them only slides them along on the GPU, so nothing is repainted while they drift.

It started as part of the Aurora Veil theme for [NerdiumShell](https://github.com/elazarza/nerdiumshell), a Windows desktop shell.

## License

MIT. No dependencies beyond Omarchy's own shell.
