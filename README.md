# `Prosecco`: stay within your project

A slight variation on the built-in Emacs `project` package, that helps you stay inside your project, without accidental project switching.

### The main reasons to use `prosecco`, instead of just `project`

| Use case | Default behavior | Prosecco behavior |
|---|---|---|
| The user kills a buffer, buries a buffer, or quits a window | Emacs switches to the most recent buffer, even if this means switching to another project | Prosecco switches to the most recent buffer within the current project |
| The user switches to another project | The user is always prompted to select a file or buffer in the target project | Prosecco tries to find the most recent file within the target project, only prompting the user as a last resort |

Furthermore, `prosecco` limits the list of buffers suggested by the completion system to those belonging to the current project, plus orphan buffers. 
Override this limiting with the universal argument.

### How to use

The minor `prosecco-mode` hijacks the standard buffer keymaps `C-x b` and `C-x k` and binds them to their `prosecco` equivalents, for minimal cognitive overhead. 
But it is totally fine to bind `prosecco` commands to any keys without enabling the mode. 

The `prosecco-prefix-map` mirrors the `project-prefix-map`, replacing a few commands with ther `prosecco` equivalents. `prosecco-mode` binds this prefix map to `C-x p`.
