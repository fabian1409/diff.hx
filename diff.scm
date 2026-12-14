(require "helix/components.scm")
(require "helix/editor.scm")
(require "helix/misc.scm")
(require "helix/static.scm")
(require-builtin helix/core/text as text.)
(#%require-dylib "libdiff_hx" (only-in diff-change diff-file))

(provide show-diff-change
         show-diff-file
         diff-configure)

;; ---------------------------------------------------------------------------
;; Getting the change. The Rust library (see src/) finds it with the same code
;; as Helix's diff gutter.

;; kind is 'context, 'add, 'del or 'meta. pieces is empty, or text split into
;; (text scopes) for syntax highlighting, with theme scopes from outermost to
;; innermost. old and new are the line's 1-based numbers in HEAD and the
;; buffer, or #f.
(struct DiffLine (kind text pieces old new) #:transparent)
(struct DiffHunk (header lines) #:transparent)

(define (diff-line-from value)
  (DiffLine (string->symbol (list-ref value 0))
            (list-ref value 1)
            (list-ref value 2)
            (list-ref value 3)
            (list-ref value 4)))

;; Compares HEAD with text. Returns (list 'ok hunk) for the hunk at the 0-based
;; line, (list 'ok #f) if there isn't one, or (list 'error message). Context
;; lines are highlighted as language, a Helix language name.
(define (diff-load path text line language)
  (define result (diff-change path text line language))
  (define status (car result))
  (cond
    [(equal? status "change")
     (define lines (map diff-line-from (list-ref result 2)))
     (list 'ok (DiffHunk (list-ref result 1) lines))]
    [(equal? status "none") (list 'ok #f)]
    [else (list 'error (list-ref result 1))]))

;; Compares rev, a branch, tag or commit, or HEAD if it's #f, with text. Returns
;; (list 'ok lines) with every line of the file, (list 'ok #f) if nothing
;; changed, or (list 'error message).
(define (diff-load-file path text language [rev #f])
  (define result (diff-file path text language (or rev "")))
  (define status (car result))
  (cond
    [(equal? status "file") (list 'ok (map diff-line-from (list-ref result 2)))]
    [(equal? status "none") (list 'ok #f)]
    [else (list 'error (list-ref result 1))]))

;; ---------------------------------------------------------------------------
;; Layout

;; Makes text safe to draw: expands tabs and replaces control characters
(define (diff-clean text)
  (define (clean-char ch)
    (define code (char->integer ch))
    (cond
      [(= code 9) "    "]
      [(= code 13) ""]
      [(or (< code 32) (= code 127)) "?"]
      [else (string ch)]))
  (apply string-append (map clean-char (string->list text))))

(define *diff-zero-width-ranges*
  '((#x0300 #x036F) (#x200B #x200F) (#x20D0 #x20FF) (#xFE00 #xFE0E)))

(define *diff-wide-ranges*
  '((#x1100 #x115F) (#x2E80 #x303E) (#x3041 #xA4CF) (#xAC00 #xD7A3)
    (#xF900 #xFAFF) (#xFE30 #xFE6F) (#xFF00 #xFF60) (#xFFE0 #xFFE6)
    (#x1F300 #x1F64F) (#x1F680 #x1F6FF) (#x1F900 #x1FAFF) (#x20000 #x3FFFD)
    ;; Other wide symbols and emoji
    (#x231A #x231B) (#x2329 #x232A) (#x23E9 #x23EC) (#x23F0 #x23F0) (#x23F3 #x23F3)
    (#x25FD #x25FE) (#x2614 #x2615) (#x2630 #x2637) (#x2648 #x2653) (#x267F #x267F)
    (#x268A #x268F) (#x2693 #x2693) (#x26A1 #x26A1) (#x26AA #x26AB) (#x26BD #x26BE)
    (#x26C4 #x26C5) (#x26CE #x26CE) (#x26D4 #x26D4) (#x26EA #x26EA) (#x26F2 #x26F3)
    (#x26F5 #x26F5) (#x26FA #x26FA) (#x26FD #x26FD) (#x2705 #x2705) (#x270A #x270B)
    (#x2728 #x2728) (#x274C #x274C) (#x274E #x274E) (#x2753 #x2755) (#x2757 #x2757)
    (#x2795 #x2797) (#x27B0 #x27B0) (#x27BF #x27BF) (#x2B1B #x2B1C) (#x2B50 #x2B50)
    (#x2B55 #x2B55) (#xA960 #xA97C) (#xFE10 #xFE19) (#x16FE0 #x18D08) (#x1AFF0 #x1B2FB)
    (#x1D300 #x1D376) (#x1F004 #x1F004) (#x1F0CF #x1F0CF) (#x1F18E #x1F18E)
    (#x1F191 #x1F19A) (#x1F200 #x1F265) (#x1F7E0 #x1F7EB) (#x1F7F0 #x1F7F0)))

(define (diff-in-ranges? code ranges)
  (cond
    [(null? ranges) #f]
    [(and (>= code (car (car ranges))) (<= code (cadr (car ranges)))) #t]
    [else (diff-in-ranges? code (cdr ranges))]))

;; Approximate, because Steel has no display width function. Doesn't handle
;; joined emoji. U+FE0F, which makes the character before it an emoji, counts
;; as one column because it can make that character wide. Too wide leaves a
;; gap, but too narrow breaks the border.
(define (diff-char-width ch)
  (define code (char->integer ch))
  (cond
    [(< code #x0300) 1]
    [(diff-in-ranges? code *diff-zero-width-ranges*) 0]
    [(diff-in-ranges? code *diff-wide-ranges*) 2]
    [else 1]))

(define (diff-text-width text)
  (apply + (map diff-char-width (string->list text))))

(define (diff-spaces count)
  (if (> count 0) (make-string count #\space) ""))

;; Returns exactly width columns of text, starting at column left. If an edge
;; cuts through a wide character, its visible column becomes a space.
(define (diff-slice text left width)
  (define right (+ left width))
  (let loop ([chars (string->list text)] [col 0] [used 0] [kept? #f] [acc '()])
    (cond
      [(or (null? chars) (and (>= col right) (> (diff-char-width (car chars)) 0)))
       (apply string-append (reverse (cons (diff-spaces (- width used)) acc)))]
      [else
       (define ch (car chars))
       (define char-width (diff-char-width ch))
       (define end (+ col char-width))
       (define visible (- (min end right) (max col left)))
       (cond
         [(= char-width 0)
          (loop (cdr chars) col used kept? (if kept? (cons (string ch) acc) acc))]
         [(<= visible 0) (loop (cdr chars) end used #f acc)]
         [(= visible char-width)
          (loop (cdr chars) end (+ used visible) #t (cons (string ch) acc))]
         [else (loop (cdr chars) end (+ used visible) #f (cons (diff-spaces visible) acc))])])))

;; The sign column, which stays in place when scrolling sideways
(define (diff-prefix kind)
  (cond
    [(equal? kind 'add) "+ "]
    [(equal? kind 'del) "- "]
    [else "  "]))

(define *diff-min-width* 20)
(define *diff-min-height* 3)

;; Steel can't see the gutter config, so like treesitter-context.hx this assumes
;; Helix's default gutters: diagnostics and a spacer, the line numbers, then a
;; spacer and the diff signs. The whole-file view's number columns use the same
;; minimum width.
(define *diff-gutter-before-numbers* 2)
(define *diff-gutter-after-numbers* 2)
(define *diff-line-number-min-width* 3)

(define (diff-clamp n low high)
  (max low (min n high)))

;; anchor is (left row) on the screen: the column for the popup's left edge and
;; the cursor's row. The popup, including its border, starts at left, just
;; below the cursor. If there's more room above the cursor and the popup
;; doesn't fit below, it goes just above instead. It moves left if it would go
;; past the right edge. With no anchor, it's centred within 90% of the screen.
;; Returns (x y w h), or #f if the screen is too small.
(define (diff-geometry screen-w screen-h content-w content-h anchor)
  (define wanted-w (max *diff-min-width* (+ content-w 2)))
  (define wanted-h (max *diff-min-height* (+ content-h 2)))
  (define (fits? w h) (and (>= w *diff-min-width*) (>= h *diff-min-height*)))
  (if anchor
      (let* ([left (car anchor)]
             [row (cadr anchor)]
             [room-below (- screen-h row 1)]
             [below? (or (>= room-below wanted-h) (>= room-below row))]
             [w (min screen-w wanted-w)]
             [h (min wanted-h (if below? room-below row))])
        (and (fits? w h)
             (list (diff-clamp left 0 (- screen-w w)) (if below? (+ row 1) (- row h)) w h)))
      (let ([w (min (quotient (* 90 screen-w) 100) wanted-w)]
            [h (min (quotient (* 90 screen-h) 100) wanted-h)])
        (and (fits? w h) (list (quotient (- screen-w w) 2) (quotient (- screen-h h) 2) w h)))))

;; ---------------------------------------------------------------------------
;; Popup

;; kind is a DiffLine kind. gutter, the line numbers or "", and prefix, the
;; sign, stay in place when scrolling. spans are the highlighted parts of text,
;; each (start end text scopes), where start and end are columns of text.
(struct DiffRow (kind gutter prefix text spans))

;; Turns a DiffLine's pieces into spans. Pieces with no scopes are left out.
(define (diff-spans pieces)
  (let loop ([pieces pieces] [col 0] [spans '()])
    (if (null? pieces)
        (reverse spans)
        (let* ([text (diff-clean (car (car pieces)))]
               [scopes (cadr (car pieces))]
               [end (+ col (diff-text-width text))])
          (loop (cdr pieces) end (if (null? scopes) spans (cons (list col end text scopes) spans)))))))

;; The rows, widths and anchor are prepared once, when the popup opens. anchor
;; is (left row) in screen coordinates: where the file's text starts in the
;; focused view and the cursor's row, or #f if the cursor wasn't visible.
;; Drawing updates page, max-top and max-left. g-pending? is #t after g, while
;; waiting for the key that completes gg or ge.
(struct DiffView
        (rows prefix-width code-width content-width anchor top left page max-top max-left g-pending?)
  #:mutable)

(define (diff-widest texts)
  (apply max (cons 0 (map diff-text-width texts))))

(define (diff-row-from line gutter)
  (define kind (DiffLine-kind line))
  (DiffRow kind
           gutter
           (diff-prefix kind)
           (diff-clean (DiffLine-text line))
           (diff-spans (DiffLine-pieces line))))

;; prefix-width is the width of each row's gutter and sign
(define (diff-view-from rows prefix-width anchor)
  (define code-rows (filter (lambda (row) (not (equal? (DiffRow-kind row) 'meta))) rows))
  (define code-width (diff-widest (map DiffRow-text code-rows)))
  (define text-width (diff-widest (map DiffRow-text rows)))
  (DiffView rows
            prefix-width
            code-width
            (+ prefix-width text-width)
            anchor
            0
            0
            1
            0
            0
            #f))

(define (diff-make-view hunk anchor)
  (diff-view-from (map (lambda (line) (diff-row-from line "")) (DiffHunk-lines hunk))
                  (diff-text-width (diff-prefix 'context))
                  anchor))

;; For themes without diff.plus or diff.minus colours. From the user's gitu
;; config.
(define *diff-default-added-color* (Color/rgb 152 195 121)) ; changed_new, tag_new #98C379
(define *diff-default-removed-color* (Color/rgb 224 108 117)) ; changed_old, tag_old #E06C75

;; For popups whose background isn't an RGB colour, so can't be mixed with
(define *diff-default-added-tint* (Color/rgb 18 56 38))
(define *diff-default-removed-tint* (Color/rgb 74 29 36))

;; How much of the added or removed colour is mixed into the background
(define *diff-tint-percent* 25)

;; Set with diff-configure; #f means the theme's colour
(define *diff-added-color* #f)
(define *diff-removed-color* #f)

;; For the background and border. Like Helix's own windows, it doesn't use the
;; ui.text colour.
(define (diff-frame-style)
  (define popup (theme-scope-ref "ui.popup"))
  (if (style->bg popup) popup (theme-scope-ref "ui.background")))

(define (diff-text-style frame-style)
  (define fg (style->fg (theme-scope-ref "ui.text")))
  (if fg (style-fg frame-style fg) frame-style))

(define (diff-scroll-to! view top left)
  (set-DiffView-top! view (diff-clamp top 0 (DiffView-max-top view)))
  (set-DiffView-left! view (diff-clamp left 0 (DiffView-max-left view))))

;; Sets the scroll limits for inner-w by inner-h of rows, and keeps the scroll
;; position within them
(define (diff-fit-page! view inner-w inner-h)
  (define code-space (max 0 (- inner-w (DiffView-prefix-width view))))
  (set-DiffView-page! view inner-h)
  (set-DiffView-max-top! view (max 0 (- (length (DiffView-rows view)) inner-h)))
  (set-DiffView-max-left! view (max 0 (- (DiffView-code-width view) code-space)))
  (diff-scroll-to! view (DiffView-top view) (DiffView-left view)))

;; The gutter and sign, which stay in place when scrolling sideways
(define (diff-row-fixed row)
  (string-append (DiffRow-gutter row) (DiffRow-prefix row)))

;; Only code scrolls sideways
(define (diff-row-text row left width)
  (define kind (DiffRow-kind row))
  (define fixed (diff-row-fixed row))
  (define offset (if (equal? kind 'meta) 0 left))
  (define text-width (max 0 (- width (diff-text-width fixed))))
  (diff-slice (string-append fixed (diff-slice (DiffRow-text row) offset text-width)) 0 width))

(define (diff-draw-frame frame x y w h style)
  (define popup-area (area x y w h))
  (buffer/clear-with frame popup-area style)
  (block/render frame popup-area (make-block style style "all" "rounded")))

;; The colour of an added or removed row, like the gutter's, or #f for other
;; rows
(define (diff-row-color row)
  (define kind (DiffRow-kind row))
  (cond
    [(equal? kind 'add)
     (or *diff-added-color* (style->fg (theme-scope-ref "diff.plus")) *diff-default-added-color*)]
    [(equal? kind 'del)
     (or *diff-removed-color* (style->fg (theme-scope-ref "diff.minus")) *diff-default-removed-color*)]
    [else #f]))

(define (diff-rgb? color)
  (and color (Color-red color) #t))

(define (diff-mix-channel color-channel bg-channel)
  (quotient (+ (* color-channel *diff-tint-percent*) (* bg-channel (- 100 *diff-tint-percent*))) 100))

;; The background of an added or removed row: its colour mixed into the
;; popup's background
(define (diff-tint row color bg)
  (if (and (diff-rgb? color) (diff-rgb? bg))
      (Color/rgb (diff-mix-channel (Color-red color) (Color-red bg))
                 (diff-mix-channel (Color-green color) (Color-green bg))
                 (diff-mix-channel (Color-blue color) (Color-blue bg)))
      (if (equal? (DiffRow-kind row) 'add) *diff-default-added-tint* *diff-default-removed-tint*)))

;; The colour of the innermost scope that the theme gives one, on style, or #f.
;; theme-scope-ref falls back from keyword.control to keyword.
(define (diff-scope-style scopes style)
  (let loop ([scopes (reverse scopes)])
    (if (null? scopes)
        #f
        (let ([fg (style->fg (theme-scope-ref (car scopes)))])
          (if fg (style-fg style fg) (loop (cdr scopes)))))))

;; Draws the visible part of each span over the row
(define (diff-draw-spans row frame x y left inner-w style)
  (define prefix-width (diff-text-width (diff-row-fixed row)))
  (define right (+ left (max 0 (- inner-w prefix-width))))
  (for-each (lambda (span)
              (let* ([span-start (list-ref span 0)]
                     [start (max span-start left)]
                     [end (min (list-ref span 1) right)]
                     [span-style (diff-scope-style (list-ref span 3) style)])
                (when (and span-style (< start end))
                  (frame-set-string! frame
                                     (+ x prefix-width (- start left))
                                     y
                                     (diff-slice (list-ref span 2) (- start span-start) (- end start))
                                     span-style))))
            (DiffRow-spans row)))

;; Added and removed rows have a tinted background, across the gutter too, and a
;; bold sign in their colour. Line numbers are in the theme's ui.linenr colour.
(define (diff-draw-row row frame x y left inner-w style)
  (define color (diff-row-color row))
  (define row-style (if color (style-bg style (diff-tint row color (style->bg style))) style))
  (define gutter-width (diff-text-width (DiffRow-gutter row)))
  (frame-set-string! frame x y (diff-row-text row left inner-w) row-style)
  (diff-draw-spans row frame x y left inner-w row-style)
  ;; The meta row's gutter is blank
  (when (and (> gutter-width 0) (not (equal? (DiffRow-kind row) 'meta)))
    (let ([linenr (style->fg (theme-scope-ref "ui.linenr"))])
      (when linenr
        (frame-set-string! frame
                           x
                           y
                           (diff-slice (DiffRow-gutter row) 0 (min gutter-width inner-w))
                           (style-fg row-style linenr)))))
  (when (and color (< gutter-width inner-w))
    (frame-set-string! frame
                       (+ x gutter-width)
                       y
                       (diff-slice (DiffRow-prefix row) 0 1)
                       (style-with-bold (style-fg row-style color)))))

(define (diff-draw-rows view frame x y inner-w inner-h style)
  (define left (DiffView-left view))
  ;; list-tail skips whole blocks of the list, but drop walks it row by row
  (let loop ([rows (list-tail (DiffView-rows view) (DiffView-top view))] [i 0])
    (unless (or (null? rows) (>= i inner-h))
      (diff-draw-row (car rows) frame x (+ y i) left inner-w style)
      (loop (cdr rows) (+ i 1)))))

(define (diff-render view rect frame)
  (define row-count (length (DiffView-rows view)))
  (define anchor (DiffView-anchor view))
  (define geometry
    (diff-geometry (area-width rect)
                   (area-height rect)
                   (DiffView-content-width view)
                   row-count
                   (and anchor
                        (list (- (car anchor) (area-x rect)) (- (cadr anchor) (area-y rect))))))
  (when geometry
    (let* ([x (+ (area-x rect) (list-ref geometry 0))]
           [y (+ (area-y rect) (list-ref geometry 1))]
           [w (list-ref geometry 2)]
           [h (list-ref geometry 3)]
           [inner-w (- w 2)]
           [inner-h (- h 2)]
           [frame-style (diff-frame-style)])
      (diff-fit-page! view inner-w inner-h)
      (diff-draw-frame frame x y w h frame-style)
      (diff-draw-rows view
                      frame
                      (+ x 1)
                      (+ y 1)
                      inner-w
                      inner-h
                      (diff-text-style frame-style)))))

(define (diff-handle-key view event)
  (define ctrl? (equal? (key-event-modifier event) key-modifier-ctrl))
  (define ch (key-event-char event))
  (define (plain? expected) (and (not ctrl?) (equal? ch expected)))
  (define (with-ctrl? expected) (and ctrl? (equal? ch expected)))
  (define half-page (max 1 (quotient (DiffView-page view) 2)))
  (define (scroll! rows columns)
    (diff-scroll-to! view (+ (DiffView-top view) rows) (+ (DiffView-left view) columns))
    event-result/consume)
  (define (jump! top)
    (diff-scroll-to! view top (DiffView-left view))
    event-result/consume)
  ;; Any other key after g cancels it and does its own action
  (define g-pending? (DiffView-g-pending? view))
  (set-DiffView-g-pending?! view #f)
  (cond
    [(and g-pending? (plain? #\g)) (jump! 0)]
    [(and g-pending? (plain? #\e)) (jump! (DiffView-max-top view))]
    [(plain? #\g)
     (set-DiffView-g-pending?! view #t)
     event-result/consume]
    [(or (key-event-escape? event) (plain? #\q)) event-result/close]
    [(with-ctrl? #\d) (scroll! half-page 0)]
    [(with-ctrl? #\u) (scroll! (- 0 half-page) 0)]
    [(or (key-event-down? event) (plain? #\j)) (scroll! 1 0)]
    [(or (key-event-up? event) (plain? #\k)) (scroll! -1 0)]
    [(or (key-event-right? event) (plain? #\l)) (scroll! 0 4)]
    [(or (key-event-left? event) (plain? #\h)) (scroll! 0 -4)]
    ;; Keep other keys from reaching the editor
    [else event-result/consume]))

(define (diff-handle-event view event)
  (cond
    [(key-event? event) (diff-handle-key view event)]
    ;; Otherwise they reach the editor, and a paste would change the file
    [(or (paste-event? event) (mouse-event? event)) event-result/consume]
    [else event-result/ignore]))

;; ---------------------------------------------------------------------------
;; Whole-file view

;; A line number right-aligned to width, or blank without one
(define (diff-number-column number width)
  (define text (if number (int->string number) ""))
  (string-append (diff-spaces (- width (string-length text))) text))

;; The old and new line numbers of a row
(define (diff-file-gutter old new old-width new-width)
  (string-append (diff-number-column old old-width) " " (diff-number-column new new-width) " "))

;; Wide enough for the largest of numbers, some of which may be #f
(define (diff-number-width numbers)
  (max *diff-line-number-min-width*
       (apply max (cons 0 (map (lambda (n) (string-length (int->string n))) (filter number? numbers))))))

;; The index of the row showing the buffer's 0-based line, or the row count if
;; it's after the last line
(define (diff-file-row lines line)
  (let loop ([lines lines] [index 0])
    (cond
      [(null? lines) index]
      [(and (DiffLine-new (car lines)) (> (DiffLine-new (car lines)) line)) index]
      [else (loop (cdr lines) (+ index 1))])))

(define (diff-make-file-view lines)
  (define old-width (diff-number-width (map DiffLine-old lines)))
  (define new-width (diff-number-width (map DiffLine-new lines)))
  (define rows
    (map (lambda (line)
           (diff-row-from line
                          (diff-file-gutter (DiffLine-old line) (DiffLine-new line) old-width new-width)))
         lines))
  (diff-view-from rows (+ old-width new-width 2 (diff-text-width (diff-prefix 'context))) #f))

;; The part of the screen to fill: view-area, or rect without one, without its
;; bottom row, cut to rect. In a view, the bottom row is the status line, and
;; on the screen it's the command line. Returns (x y w h).
(define (diff-file-area view-area rect)
  (define outer (or view-area rect))
  (define left (max (area-x outer) (area-x rect)))
  (define top (max (area-y outer) (area-y rect)))
  (define right (min (+ (area-x outer) (area-width outer)) (+ (area-x rect) (area-width rect))))
  (define bottom (min (+ (area-y outer) (area-height outer) -1) (+ (area-y rect) (area-height rect))))
  (list left top (max 0 (- right left)) (max 0 (- bottom top))))

;; Covers the focused view. Its area is looked up each time, because it changes
;; when the terminal is resized.
(define (diff-file-render view rect frame)
  (define fill (diff-file-area (editor-focused-buffer-area) rect))
  (define x (list-ref fill 0))
  (define y (list-ref fill 1))
  (define w (list-ref fill 2))
  (define h (list-ref fill 3))
  (when (and (> w 0) (> h 0))
    (let ([frame-style (diff-frame-style)])
      (diff-fit-page! view w h)
      (buffer/clear-with frame (area x y w h) frame-style)
      (diff-draw-rows view frame x y w h (diff-text-style frame-style)))))

;; ---------------------------------------------------------------------------
;; Commands

(define (diff-open path text line language anchor)
  (define result (diff-load path text line language))
  (define value (list-ref result 1))
  (cond
    [(equal? (car result) 'error) (set-error! (string-append "diff.hx: " value))]
    [value
     (push-component! (new-component! "show-diff-change"
                                      (diff-make-view value anchor)
                                      diff-render
                                      (hash "handle_event" diff-handle-event)))]
    [else (set-status! "No change at cursor")]))

;; The gutter's width when the last line number is last-line
(define (diff-gutter-width last-line)
  (+ *diff-gutter-before-numbers*
     (max *diff-line-number-min-width* (string-length (int->string last-line)))
     *diff-gutter-after-numbers*))

;; The last line number Helix shows. It doesn't number the empty line after a
;; final newline.
(define (diff-last-line rope text)
  (define count (text.rope-len-lines rope))
  (if (ends-with? text "\n") (- count 1) count))

;; Where the popup starts in the focused view, and the cursor's row, or #f if
;; the cursor isn't visible. It covers the diff signs, so its border sits just
;; before the file's text and the line numbers stay visible.
(define (diff-anchor rope text)
  (define position (car (current-cursor)))
  (define view-area (editor-focused-buffer-area))
  (define view-left (if view-area (area-x view-area) 0))
  (define left (+ view-left (- (diff-gutter-width (diff-last-line rope text)) 1)))
  (and position (list left (position-row position))))

;; Helix's language name for the document, or "" if it has none
(define (diff-language doc-id)
  (or (editor-document->language doc-id) ""))

;;@doc
;; Show the git diff hunk at the cursor
(define (show-diff-change)
  (define doc-id (editor->doc-id (editor-focus)))
  (define path (editor-document->path doc-id))
  (define rope (editor->text doc-id))
  (define text (text.rope->string rope))
  (if path
      (diff-open path text (get-current-line-number) (diff-language doc-id) (diff-anchor rope text))
      (set-status! "Buffer has no file")))

;; place is (line row): the cursor's 0-based buffer line and its row in the
;; view, or #f to start at the top. Drawing keeps top within the rows. rev is
;; the revision to compare with, or #f for HEAD.
(define (diff-file-open path text language place rev)
  (define result (diff-load-file path text language rev))
  (define value (list-ref result 1))
  (cond
    [(equal? (car result) 'error) (set-error! (string-append "diff.hx: " value))]
    [value
     (define view (diff-make-file-view value))
     (when place
       (set-DiffView-top! view (max 0 (- (diff-file-row value (car place)) (cadr place)))))
     (push-component! (new-component! "show-diff-file"
                                      view
                                      diff-file-render
                                      (hash "handle_event" diff-handle-event)))]
    [rev (set-status! (string-append "No changes in this file since " rev))]
    [else (set-status! "No changes in this file")]))

;; The cursor's line and its row in the focused view, or #f if it isn't visible.
;; The whole-file view shows that line on the same row, so the file stays where
;; it was, with any rows added or removed above it pushing the rest up.
(define (diff-file-place)
  (define cursor (car (current-cursor)))
  (define view-area (editor-focused-buffer-area))
  (define view-top (if view-area (area-y view-area) 0))
  (if cursor (list (get-current-line-number) (- (position-row cursor) view-top)) #f))

;;@doc
;; Show the whole file with every git change in place. Compares with HEAD, or
;; with rev, a branch, tag or commit, if given.
(define (show-diff-file [rev #f])
  (define doc-id (editor->doc-id (editor-focus)))
  (define path (editor-document->path doc-id))
  (define text (text.rope->string (editor->text doc-id)))
  (if path
      (diff-file-open path text (diff-language doc-id) (diff-file-place) rev)
      (set-status! "Buffer has no file")))

;;@doc
;; Set the colours of added and removed lines, used for their signs and mixed
;; into their backgrounds. Each is a Color, or #f to use the theme's diff.plus
;; or diff.minus colour. Each call sets both.
(define (diff-configure #:added [added #f] #:removed [removed #f])
  (set! *diff-added-color* added)
  (set! *diff-removed-color* removed))
