;; Stand-ins for helix/editor.scm, used only by the tests
(provide editor-focus editor->doc-id editor-document->path editor->text current-cursor
         editor-focused-buffer-area editor-document->language
         stub-set-document! stub-set-cursor! stub-set-view-area! stub-set-language!)

;; The document's language name, or #f
(define *language* #f)
(define (stub-set-language! language) (set! *language* language))
(define (editor-document->language doc) *language*)

;; The cursor's screen position, made with position, or #f if it isn't visible
(define *cursor* #f)
(define (stub-set-cursor! position) (set! *cursor* position))
(define (current-cursor) (list *cursor* 'block))

;; The focused view's area, made with area, or #f
(define *view-area* #f)
(define (stub-set-view-area! rect) (set! *view-area* rect))
(define (editor-focused-buffer-area) *view-area*)

(define *path* #f)
(define *text* "")
(define (stub-set-document! path text)
  (set! *path* path)
  (set! *text* text))

(define (editor-focus) 'view)
(define (editor->doc-id view) 'doc)
(define (editor-document->path doc) *path*)
(define (editor->text doc) *text*)
