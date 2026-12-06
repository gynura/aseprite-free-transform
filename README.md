<p align="center">
  <img src="assets/logo.png" width="144" height="144" alt="Free Transform pixel-art icon with four corner handles">
</p>

<h1 align="center">Aseprite Free Transform</h1>

<p align="center">Move, rotate, scale, and warp pixel art with four independent corner handles.</p>

<p align="center">
  <a href="https://raw.githubusercontent.com/gynura/aseprite-free-transform/main/free-transform.aseprite-extension"><strong>Download Free Transform</strong></a>
  ·
  <a href="#install">Installation</a>
  ·
  <a href="#set-a-keyboard-shortcut">Keyboard shortcut</a>
</p>

## Install

Requires Aseprite 1.3.15 or later.

1. Download [Free Transform for Aseprite](https://raw.githubusercontent.com/gynura/aseprite-free-transform/main/free-transform.aseprite-extension).
2. In Aseprite, open **Preferences → Extensions → Add Extension** and choose the downloaded file. Enable **Free Transform** if prompted.

## Use

1. Select an editable, transparent image cel.
2. Choose **Edit → Free Transform…**.
3. Drag a corner to reshape the image, drag inside to move it, or hold **Shift** while dragging to rotate. Scroll to zoom. The blue outline marks the sprite canvas.
4. Click **Apply** to commit the transform as one undoable edit, **Reset** to restore the starting geometry and view, or **Cancel** to discard the preview.

Free Transform affects the entire active cel on the current frame and ignores the marquee selection. It supports RGB, grayscale, and indexed images. Unlink linked cels before transforming them. Background, reference, tilemap, and locked layers are excluded. The transformed cel can extend past the sprite canvas.

## Rotate pixel art

Hold **Shift** and drag to rotate. The angle snaps near quarter turns. By default, rotation uses pixel coverage to choose colors and opacity values from the original cel, so edges stay hard and indexed cels retain their palette indices. Enable **Smooth rotation** on an RGB or grayscale cel if you want blended edges.

## Set a keyboard shortcut

Open **Edit → Keyboard Shortcuts**, search for **Free Transform**, and assign your preferred keys. You can then launch Free Transform directly from the canvas. Aseprite's built-in Transform still uses **Ctrl+T** (**Cmd+T** on macOS) by default.

## Build the extension

From the repository root, run:

```sh
zip -j free-transform.aseprite-extension package.json free-transform.lua
```
