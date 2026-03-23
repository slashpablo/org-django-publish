;;; org-django-publish.el --- Publish org-mode articles to Django sites -*- lexical-binding: t -*-

;; Author: Pablo
;; Version: 0.1.0
;; Package-Requires: ((emacs "27.1") (org "9.0"))
;; Keywords: org, django, publishing

;;; Commentary:
;;
;; Minor mode that publishes an org-mode file as an article to a Django site.
;;
;; Usage:
;;   1. Place a .django-publish.el config file at your articles directory root
;;   2. Open any article .org file in that directory
;;   3. C-c C-p to publish
;;
;; Config file format (.django-publish.el):
;;   ((host . "azvps")
;;    (path . "/var/www/mysite")
;;    (venv . "/var/www/mysite/venv"))
;;
;; Org file properties:
;;   #+TITLE:     Article title (required)
;;   #+SLUG:      URL slug (required)
;;   #+STATUS:    draft | published (default: draft)
;;   #+TAGS:      comma-separated tag names
;;   #+FEATURED:  true | false (default: false)
;;   #+PUBLISHED: YYYY-MM-DD (default: today)

;;; Code:

(require 'org)
(require 'ox-md)
(require 'json)

(defgroup org-django-publish nil
  "Publish org files to Django sites."
  :group 'org)

(defcustom org-django-publish-config-file ".django-publish.el"
  "Name of the per-project config file."
  :type 'string
  :group 'org-django-publish)

;;; Config discovery

(defun org-django-publish--find-config ()
  "Walk up from current file to find .django-publish.el."
  (let ((dir (file-name-directory (buffer-file-name))))
    (locate-dominating-file dir org-django-publish-config-file)))

(defun org-django-publish--load-config ()
  "Return project config alist, or nil if not found."
  (let ((root (org-django-publish--find-config)))
    (when root
      (let ((config-file (expand-file-name org-django-publish-config-file root)))
        (with-temp-buffer
          (insert-file-contents config-file)
          (read (current-buffer)))))))

;;; Org property parsing

(defun org-django-publish--get-property (key)
  "Get a file-level org property by KEY."
  (cadr (assoc key (org-collect-keywords (list key)))))

(defun org-django-publish--parse-buffer ()
  "Parse current org buffer into an article plist."
  (list
   :title     (org-django-publish--get-property "TITLE")
   :slug      (org-django-publish--get-property "SLUG")
   :status    (or (org-django-publish--get-property "STATUS") "draft")
   :tags      (org-django-publish--get-property "TAGS")
   :featured  (string= "true" (or (org-django-publish--get-property "FEATURED") "false"))
   :published (or (org-django-publish--get-property "PUBLISHED")
                  (format-time-string "%Y-%m-%d"))
   :body      (org-django-publish--export-body)))

;;; Markdown export

(defun org-django-publish--export-body ()
  "Export current org buffer body to a Markdown string."
  (let ((org-export-show-temporary-export-buffer nil))
    (org-export-as 'md nil nil t)))

;;; SSH dispatch

(defun org-django-publish--build-command (config)
  "Build the SSH command string from CONFIG. Reads JSON from stdin."
  (let* ((host (alist-get 'host config))
         (path (alist-get 'path config))
         (venv (alist-get 'venv config))
         (python (concat venv "/bin/python"))
         (manage (concat path "/manage.py")))
    (format "ssh %s '%s %s publish_article --stdin'"
            host python manage)))

(defun org-django-publish--dispatch (config article)
  "Send ARTICLE to the Django site described by CONFIG via stdin."
  (let* ((payload (json-encode article))
         (cmd (org-django-publish--build-command config))
         (buf (get-buffer-create "*org-django-publish*")))
    (with-current-buffer buf (erase-buffer))
    (message "Publishing '%s'..." (plist-get article :title))
    (let ((proc (make-process
                 :name "org-django-publish"
                 :buffer buf
                 :command (list "bash" "-c" cmd)
                 :sentinel (lambda (proc event)
                             (if (string= event "finished\n")
                                 (message "✓ Published: %s [%s]"
                                          (plist-get article :slug)
                                          (plist-get article :status))
                               (message "✗ Publish failed — see *org-django-publish* buffer")
                               (display-buffer buf))))))
      (process-send-string proc payload)
      (process-send-eof proc))))

;;; Entry point

;;;###autoload
(defun org-django-publish ()
  "Publish the current org buffer to its configured Django site."
  (interactive)
  (unless (buffer-file-name)
    (user-error "Buffer is not visiting a file"))
  (unless (derived-mode-p 'org-mode)
    (user-error "Not in org-mode"))
  (let ((config (org-django-publish--load-config)))
    (unless config
      (user-error "No .django-publish.el found in any parent directory"))
    (let ((article (org-django-publish--parse-buffer)))
      (unless (plist-get article :title)
        (user-error "Missing #+TITLE property"))
      (unless (plist-get article :slug)
        (user-error "Missing #+SLUG property"))
      (org-django-publish--dispatch config article))))

;;; Minor mode

;;;###autoload
(define-minor-mode org-django-publish-mode
  "Minor mode for publishing org files to Django sites."
  :lighter " ODP"
  :keymap (let ((map (make-sparse-keymap)))
            (define-key map (kbd "C-c C-p") #'org-django-publish)
            map))

;;;###autoload
(defun org-django-publish-mode-maybe ()
  "Enable `org-django-publish-mode' if a project config is found."
  (when (and (buffer-file-name)
             (derived-mode-p 'org-mode)
             (org-django-publish--find-config))
    (org-django-publish-mode 1)))

;;;###autoload
(add-hook 'org-mode-hook #'org-django-publish-mode-maybe)

(provide 'org-django-publish)
;;; org-django-publish.el ends here
