# `prosecco`: stay within your project

## What

A slight variation on the built-in Emacs `project` package. It helps you stay inside your project, without accidental project switching, when doing normal stuff like killing or burying a buffer.

`prosecco` can also help you to
- save all file buffes in the current project
- kill all project buffers except the current one
- kill all open projects except the current one

## Why

If you find yourself switching a lot between projects, you might find the default behavior of Emacs a little annoying. `prosecco` tries to remediate that.

| Use case | Default behavior | Prosecco behavior |
|---|---|---|
| The user kills a buffer, buries a buffer, or quits a window | Emacs switches to the most recent buffer, even if this means switching to another project | Emacs switches to the most recent buffer within the current project |
| The user switches to another project | The user is always prompted to select a file or buffer in the target project | Prosecco tries to find the most recent file within the target project, only prompting the user as a last resort |

## How

The minor `prosecco-mode` hijacks the standard buffer keymaps `C-x b` and `C-x k` and binds them to their `prosecco` equivalents, for minimal cognitive overhead. `C-x b` offers the current project's buffers (via the built-in `project-switch-to-buffer`); use `C-u C-x b` to bypass `prosecco` and switch to any open buffer.

The mode also sets the built-in `switch-to-prev-buffer-skip`, so that whenever Emacs picks the next buffer for a window — after burying or killing a buffer, quitting a window, or with `previous-buffer` / `next-buffer` — it stays within the current project. When nothing in the project is left to show, Emacs closes a split window and leaves a sole window as it is.

It is also totally fine to bind `prosecco` commands to any keys without enabling the mode. To show the project name in the mode line, use the built-in `project-mode-line`.

The `prosecco-prefix-map` mirrors the `project-prefix-map`, replacing a few commands with ther `prosecco` equivalents. `prosecco-mode` binds this prefix map to `C-x p`.
