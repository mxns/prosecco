;;; prosecco.el --- minimal variation on the `project' package -*- lexical-binding: t; -*-

;; Author: Måns Rolandi <mxns@users.noreply.github.com>
;; Version: 0.1.0
;; Package-Requires: ((emacs "29.1") (project "0.12.0"))
;; Keywords: convenience, project
;; URL: https://github.com/mxns/prosecco

;;; Commentary:

;; Prosecco provides project-aware buffer management commands that integrate
;; with Emacs' built-in `project' package.  It offers smarter project switching,
;; buffer switching and killing, and keeps windows within the current project
;; when a buffer is killed, buried or quit.
;;
;; Features:
;; - `prosecco-switch-to-buffer': Switch to a buffer of the current project
;;   (with prefix, or outside a project: any buffer)
;; - `prosecco-kill-buffer': Kill buffer, showing another project buffer next
;;   (with prefix: kill the other buffers in the project)
;; - `prosecco-switch-project': Open project, while auto-selecting the most recent buffer
;; - `prosecco-select-project': Select open project, while auto-selecting the most recent buffer
;; - `prosecco-save-project': Save all modified file buffers in the current project
;; - `prosecco-revert-project': Revert all file buffers in the current project
;; - `prosecco-kill-project': Kill buffers in the current project (with prefix: kill buffers in other projects)
;;
;; Enable `prosecco-mode' to bind `C-x b', `C-x k' and `C-x p' to their
;; prosecco equivalents, and to make Emacs stay within the current project
;; when it picks the next buffer for a window: after burying or killing a
;; buffer, quitting a window, or with `previous-buffer' / `next-buffer'.
;;
;; For the project name in the mode line, see `project-mode-line'.

;;; Code:

(require 'project)

(defvar recentf-list)
(defvar project-current-directory-override)
(defvar project-kill-buffer-conditions)
(defvar project-ignore-buffer-conditions)

(defgroup prosecco nil
  "Project-aware buffer management."
  :group 'project
  :prefix "prosecco-")

(defun prosecco--dir-root (dir)
  "Return the expanded root of the project of DIR, or nil if none.
Never opens a closed Tramp connection: with `non-essential' set, a
remote DIR whose connection is gone counts as having no project."
  (let ((non-essential t))
    (when-let* ((project (project-current nil dir)))
      (file-name-as-directory (expand-file-name (project-root project))))))

(defun prosecco--own-project-dir-p (dir root)
  "Non-nil if the project of DIR has ROOT as its root.
ROOT is an expanded directory name.  A directory inside a project nested
under ROOT (a separate repository checked out inside it) belongs to that
nested project, so this returns nil for it, unlike a plain path prefix
check or `project-buffers'."
  (equal (prosecco--dir-root dir) root))

(defun prosecco--skip-nested-project-buffers (fn project)
  "Call FN on PROJECT, leaving out buffers of projects nested in it.
Around advice for `project-buffers', added by `prosecco-mode'.  The
built-in VC backend returns every buffer under the project root, except
in Git submodules, so a separate repository checked out inside the
project counts as part of it.  This keeps a buffer only when its own
project is PROJECT.  A buffer whose project cannot be determined is kept.
Lookups are made once per directory."
  (let ((buffers (funcall fn project))
        (root (file-name-as-directory
               (expand-file-name (project-root project))))
        (seen (make-hash-table :test #'equal)))
    (seq-filter
     (lambda (buf)
       (let ((dir (file-name-as-directory
                   (expand-file-name
                    (buffer-local-value 'default-directory buf)))))
         (or (equal dir root)
             (let ((own (gethash dir seen 'unknown)))
               (when (eq own 'unknown)
                 (let ((dir-root (prosecco--dir-root dir)))
                   (setq own (or (null dir-root) (equal dir-root root)))
                   (puthash dir own seen)))
               own))))
     buffers)))

;;;###autoload
(defun prosecco-switch-project (&optional project-path)
  "Switch to the most recently used buffer in the target project.
If PROJECT-PATH is not provided, uses `project-current-directory-override'
if set (when called via `project-switch-project'), otherwise prompts.

Falls back through: recent buffer → recent file → `project-find-file'.
The project is added to the list of known projects."
  (interactive
   (list (unless project-current-directory-override
           (project-prompt-project-dir))))
  (setq project-path (or project-current-directory-override
                         project-path))
  (unless (and (stringp project-path) (not (string-empty-p project-path)))
    (user-error "No project directory selected"))
  (let* ((expanded-project-path
          (file-name-as-directory (expand-file-name project-path)))
         (project (project-current nil expanded-project-path))
         ;; The project's real root: a subdirectory may have been chosen.
         (root (if project
                   (file-name-as-directory
                    (expand-file-name (project-root project)))
                 expanded-project-path))
         ;; `project-buffers' keeps the most-recently-used order.  It also
         ;; returns buffers of projects nested inside this one, so check
         ;; each candidate's own project.
         (most-recent-buffer
          (and project
               (seq-find (lambda (buf)
                           (and (buffer-file-name buf)
                                (prosecco--own-project-dir-p
                                 (buffer-local-value 'default-directory buf)
                                 root)))
                         (project-buffers project)))))
    (when project
      (project-remember-project project))
    (cond
     (most-recent-buffer
      (switch-to-buffer most-recent-buffer)
      (message "Switched to buffer: %s" (buffer-name most-recent-buffer)))
     (t
      (let ((most-recent-file
             (seq-find
              (lambda (file)
                (let ((file (expand-file-name file)))
                  (and (string-prefix-p root file)
                       (or (not project)
                           (prosecco--own-project-dir-p
                            (file-name-directory file) root)))))
              recentf-list)))

        (if most-recent-file
            (progn
              (find-file most-recent-file)
              (message "Opened recent file: %s" most-recent-file))
          ;; No recent buffers or files - fallback to finding a file
          (let ((default-directory expanded-project-path))
            (project-find-file))))))))

;;;###autoload
(defun prosecco-select-project ()
  "Switch to a project that has at least one open buffer.
Presents only projects with active buffers for selection, then
switches to the most recent buffer in the chosen project."
  (interactive)
  (let* ((open-projects
          (delete-dups
           (delq nil
                 (mapcar (lambda (buf)
                           (when-let* ((proj (with-current-buffer buf
                                              (project-current))))
                             (when (project--buffer-check buf project-kill-buffer-conditions)
                               (project-root proj))))
                         (buffer-list)))))
         (current-root (when-let* ((proj (project-current)))
                         (project-root proj)))
         (other-projects (remove current-root open-projects)))
    (if (null other-projects)
        (message "No other open projects")
      ;; Not `project-prompt-project-name': it only offers projects in the
      ;; known-projects list, which a project opened with plain `find-file'
      ;; never joins, and it expands remote roots, which can connect.
      (let* ((annotate (lambda (path)
                         (format "  %s" (abbreviate-file-name path))))
             (candidates (mapcar (lambda (path)
                                   (cons (file-name-nondirectory
                                          (directory-file-name path))
                                         path))
                                 other-projects))
             (selected (completing-read
                        "Switch to open project: "
                        (lambda (string pred action)
                          (if (eq action 'metadata)
                              `(metadata
                                (annotation-function . ,(lambda (name)
                                                          (funcall annotate (cdr (assoc name candidates))))))
                            (complete-with-action action candidates string pred)))
                        nil t)))
        (prosecco-switch-project (cdr (assoc selected candidates)))))))

;;;###autoload
(defun prosecco-save-project ()
  "Save all modified file buffers in the current project, without asking.
Like `project-save-some-buffers' with a prefix argument."
  (interactive)
  (if (project-current)
      (project-save-some-buffers t)
    (message "Not in a project")))

;;;###autoload
(defun prosecco-revert-project ()
  "Revert all file buffers in the current project.
For modified buffers, prompt with y (revert), n (skip), or ! (revert all
remaining without confirming)."
  (interactive)
  (if-let* ((proj (project-current)))
      (let* ((project-bufs (project-buffers proj))
             (file-bufs
              (seq-filter #'buffer-file-name project-bufs))
             (reverted 0)
             (skipped 0)
             (revert-all nil))
        (if (null file-bufs)
            (message "No file buffers in project")
          (dolist (buf file-bufs)
            (with-current-buffer buf
              (cond
               ((not (buffer-modified-p buf))
                (revert-buffer-quick)
                (setq reverted (1+ reverted)))
               (revert-all
                (revert-buffer-quick)
                (setq reverted (1+ reverted)))
               (t
                (pcase (read-char-choice
                        (format "Buffer %s modified; revert? (y/n/!) " (buffer-name buf))
                        '(?y ?n ?!))
                  (?y (revert-buffer-quick)
                      (setq reverted (1+ reverted)))
                  (?n (setq skipped (1+ skipped)))
                  (?! (setq revert-all t)
                      (revert-buffer-quick)
                      (setq reverted (1+ reverted))))))))
          (message "Reverted %d, skipped %d buffer%s"
                   reverted skipped (if (= (+ reverted skipped) 1) "" "s"))))
    (message "Not in a project")))

;;;###autoload
(defun prosecco-kill-project (arg)
  "Kill the buffers belonging to the current project.
Only the buffers that match a condition in
`project-kill-buffer-conditions' will be killed.  With the prefix
argument ARG, kill the buffers belonging to all other projects
instead, using the same conditions."
  (interactive "P")
  (if arg
      (if-let* ((current-proj (project-current)))
          (let* ((current-root (project-root current-proj))
                 (other-project-bufs
                  (seq-filter
                   (lambda (buf)
                     (when-let* ((buf-proj (with-current-buffer buf
                                            (project-current))))
                       ;; Buffer belongs to a different project
                       (and (not (equal (project-root buf-proj) current-root))
                            ;; And it matches the kill conditions
                            (project--buffer-check buf project-kill-buffer-conditions))))
                   (buffer-list))))
            (if other-project-bufs
                (when (yes-or-no-p (format "Kill %d buffers from other projects? "
                                           (length other-project-bufs)))
                  (mapc #'kill-buffer other-project-bufs)
                  (message "Killed %d buffers from other projects" (length other-project-bufs)))
              (message "No buffers from other projects to kill")))
        (message "Not in a project"))
    (project-kill-buffers)))

;;;###autoload
(defun prosecco-kill-buffer (arg)
  "Kill buffer (with completion) and switch to most recent buffer in same project.
With prefix argument ARG, kill all other project buffers instead.
If no project buffers remain, invoke `project-find-file'."
  (interactive "P")
  (let* ((proj (project-current)))
    (if (not proj)
        ;; Not in a project - simple kill
        (kill-buffer (if arg
                        (current-buffer)
                      (get-buffer (read-buffer "Kill buffer: "
                                              (current-buffer)
                                              t))))
      ;; In a project - compute filtered buffers ONCE at the start
      (let* ((project-buffers (project-buffers proj))
             (filtered-project-buffers
              (seq-filter (lambda (buf)
                            (project--buffer-check buf project-kill-buffer-conditions))
                          project-buffers))
             (buffer-to-kill
              (if arg
                  (current-buffer)
                ;; Use the already-filtered list for completion
                (get-buffer
                 (completing-read "Kill buffer: "
                                 (mapcar #'buffer-name filtered-project-buffers)
                                 nil t nil nil
                                 (buffer-name (current-buffer)))))))

        (if arg
            ;; Prefix arg: kill all other project buffers
            (let ((other-project-buffers
                   (seq-filter (lambda (buf)
                                (not (eq buf buffer-to-kill)))
                              filtered-project-buffers)))
              (when (yes-or-no-p (format "Kill %d other project buffers? "
                                        (length other-project-buffers)))
                (mapc #'kill-buffer other-project-buffers)))

          ;; No prefix arg: find a target buffer to switch to, then kill the current buffer
          (let* ((remaining-buffers
                  (seq-filter (lambda (buf)
                                (and (project--buffer-check buf project-kill-buffer-conditions)
                                     (buffer-file-name buf)
                                     (not (eq buf buffer-to-kill))))
                              (project-buffers proj)))
                 (target-buffer (car remaining-buffers)))

            (if target-buffer
                (progn (switch-to-buffer target-buffer)
                       (kill-buffer buffer-to-kill))
              ;; No buffers left in project
              (let ((default-directory (project-root proj)))
                (project-find-file)
                (kill-buffer buffer-to-kill)))))))))

;;;###autoload
(defun prosecco-switch-to-buffer (arg)
  "Switch to a buffer of the current project, with `project-switch-to-buffer'.
Outside a project, or with prefix argument ARG, choose from all buffers."
  (interactive "P")
  (call-interactively (if (or arg (not (project-current)))
                          #'switch-to-buffer
                        #'project-switch-to-buffer)))

(defun prosecco--skip-other-project-buffer (window buffer _bury-or-kill)
  "Non-nil if BUFFER is outside the project of WINDOW's current buffer.
Used as `switch-to-prev-buffer-skip' by `prosecco-mode'.  When nothing in
the project is left to show, Emacs does not switch: a split window is
closed and a sole window keeps its buffer (a killed buffer is replaced
by whatever Emacs picks)."
  (when-let* ((project (with-current-buffer (window-buffer window)
                         (project-current))))
    (not (prosecco--own-project-dir-p
          (buffer-local-value 'default-directory buffer)
          (file-name-as-directory (expand-file-name (project-root project)))))))

(defvar prosecco-prefix-map
  (let ((map (make-sparse-keymap)))
    (keymap-set map "!" #'project-shell-command)
    (keymap-set map "&" #'project-async-shell-command)
    (keymap-set map "b" #'prosecco-switch-to-buffer)
    (keymap-set map "c" #'project-compile)
    (keymap-set map "d" #'project-find-dir)
    (keymap-set map "D" #'project-dired)
    (keymap-set map "e" #'project-eshell)
    (keymap-set map "f" #'project-find-file)
    (keymap-set map "F" #'project-or-external-find-file)
    (keymap-set map "g" #'project-find-regexp)
    (keymap-set map "G" #'project-or-external-find-regexp)
    (keymap-set map "k" #'project-kill-buffers)
    (keymap-set map "o" #'project-any-command)
    (keymap-set map "p" #'prosecco-switch-project)
    (keymap-set map "r" #'project-query-replace-regexp)
    (keymap-set map "s" #'project-shell)
    (keymap-set map "v" #'project-vc-dir)
    (keymap-set map "x" #'project-execute-extended-command)
    (keymap-set map "C-b" #'project-list-buffers)
    map)
  "Keymap for prosecco project commands.
Mirrors `project-prefix-map' but uses prosecco functions for
`project-switch-to-buffer' and `project-switch-project'.")

(defvar prosecco--saved-skip nil
  "Value of `switch-to-prev-buffer-skip' before `prosecco-mode' was enabled.")

;;;###autoload
(define-minor-mode prosecco-mode
  "Minor mode for project-aware buffer management.
Binds `C-x b', `C-x k' and `C-x p' to their prosecco equivalents.

Also sets `switch-to-prev-buffer-skip', so that when Emacs picks the
next buffer for a window that shows a project buffer (after burying or
killing it, quitting the window, or with `previous-buffer' and
`next-buffer'), it only picks buffers of the same project.  Disabling
the mode restores the previous value.

And advises `project-buffers' so that a project's buffers leave out
those of projects nested inside it (see
`prosecco--skip-nested-project-buffers'), for prosecco's commands and
the built-in ones alike, such as `project-switch-to-buffer' and
`project-kill-buffers'."
  :global t
  :group 'prosecco
  :keymap
  (let ((map (make-sparse-keymap)))
    (keymap-set map "C-x b" #'prosecco-switch-to-buffer)
    (keymap-set map "C-x k" #'prosecco-kill-buffer)
    (keymap-set map "C-x p" prosecco-prefix-map)
    map)
  (if prosecco-mode
      (progn
        (unless (eq switch-to-prev-buffer-skip #'prosecco--skip-other-project-buffer)
          (setq prosecco--saved-skip switch-to-prev-buffer-skip
                switch-to-prev-buffer-skip #'prosecco--skip-other-project-buffer))
        (advice-add 'project-buffers :around
                    #'prosecco--skip-nested-project-buffers))
    (when (eq switch-to-prev-buffer-skip #'prosecco--skip-other-project-buffer)
      (setq switch-to-prev-buffer-skip prosecco--saved-skip))
    (advice-remove 'project-buffers #'prosecco--skip-nested-project-buffers)))

(provide 'prosecco)
;;; prosecco.el ends here
