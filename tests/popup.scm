(define popup-bg '(10 10 10))
(stub-set-theme! "ui.popup" (list #f popup-bg))
(stub-set-theme! "ui.text" '((200 200 200) #f))
(stub-set-theme! "ui.background" '(#f (30 30 46)))

(define (draw view x y w h)
  (stub-reset-drawing!)
  (diff-render view (area x y w h) 'frame)
  (stub-drawn))

(define (key name) (hash 'key? #t 'char #f 'mod 0 'key name))
(define (char ch) (hash 'key? #t 'char ch 'mod 0 'key #f))
(define (ctrl ch) (hash 'key? #t 'char ch 'mod 2 'key #f))
(define (press view event) (diff-handle-event view event))
(define (press-times view event count)
  (for-each (lambda (_) (press view event)) (range 0 count)))

;; The widest row is the meta row: 2 columns of prefix and 27 of text, so on a
;; 100x40 screen the popup is 31x7 at (34, 16). The @@ header isn't shown.
(define sample
  (DiffHunk "@@ -1,2 +1,3 @@"
            (list (DiffLine 'context "one" '())
                  (DiffLine 'del "\ttwo" '())
                  (DiffLine 'add "TWO" '())
                  (DiffLine 'add "three" '())
                  (DiffLine 'meta "\\ No newline at end of file" '()))))

(define (rows-of drawn) (filter (lambda (d) (= (diff-text-width (list-ref d 2)) 29)) drawn))
(define drawn (draw (diff-make-view sample #f) 0 0 100 40))
(check-equal? "draws-rows text"
              (map (lambda (d) (trim-end (list-ref d 2))) (rows-of drawn))
              (list "  one"
                    "-     two"
                    "+ TWO"
                    "+ three"
                    "  \\ No newline at end of file"))
(check-equal? "draws-rows position"
              (map (lambda (d) (list (car d) (cadr d))) (rows-of drawn))
              '((35 17) (35 18) (35 19) (35 20) (35 21)))
(check-equal? "draws-rows nothing on the border"
              (map (lambda (d) (list (car d) (cadr d) (list-ref d 2)))
                   (filter (lambda (d) (or (= (cadr d) 16) (= (cadr d) 22))) drawn))
              '())
(check-equal? "draws-rows frame"
              (list (map car (stub-cleared)) (map car (stub-blocks)))
              '(((34 16 31 7)) ((34 16 31 7))))
;; Helix's own windows don't use the ui.text colour for their borders
(define frame-style (list #f popup-bg))
(check-equal? "border matches Helix's windows"
              (begin
                (draw (diff-make-view sample #f) 0 0 100 40)
                (list (map cadr (stub-cleared)) (map cadr (stub-blocks))))
              (list (list frame-style) (list (list frame-style frame-style "all" "rounded"))))

;; Colours: added and removed rows have plain text on a background with 25% of
;; their colour mixed in, and a bold sign in their colour
(define (drawn-at row drawn)
  (map (lambda (d) (list (car d) (trim-end (list-ref d 2)) (list-ref d 3)))
       (filter (lambda (d) (= (cadr d) row)) drawn)))
(define (draw-sample) (draw (diff-make-view sample #f) 0 0 100 40))
(define (row-styles)
  (map (lambda (row) (map (lambda (d) (list-ref d 2)) (drawn-at row (draw-sample)))) '(18 19)))
(define text-fg '(200 200 200))
(define plain (list text-fg popup-bg))
(define red '(224 108 117))
(define green '(152 195 121))
(define red-tint '(63 34 36))
(define green-tint '(45 56 37))

(check-equal? "colours context and meta"
              (list (drawn-at 17 drawn) (drawn-at 21 drawn))
              (list (list (list 35 "  one" plain))
                    (list (list 35 "  \\ No newline at end of file" plain))))
;; The bold sign is drawn over the row
(check-equal? "colours removed"
              (drawn-at 18 drawn)
              (list (list 35 "-     two" (list text-fg red-tint))
                    (list 35 "-" (list red red-tint 'bold))))
(check-equal? "colours added"
              (drawn-at 19 drawn)
              (list (list 35 "+ TWO" (list text-fg green-tint))
                    (list 35 "+" (list green green-tint 'bold))))

(stub-set-theme! "diff.plus" '((100 200 100) #f))
(check-equal? "theme's diff colour"
              (row-styles)
              (list (list (list text-fg red-tint) (list red red-tint 'bold))
                    (list (list text-fg '(32 57 32)) (list '(100 200 100) '(32 57 32) 'bold))))
(diff-configure #:added (Color/rgb 1 2 3))
(check-equal? "configured colour replaces the theme's, and only its own"
              (row-styles)
              (list (list (list text-fg red-tint) (list red red-tint 'bold))
                    (list (list text-fg '(7 8 8)) (list '(1 2 3) '(7 8 8) 'bold))))
(diff-configure)
(stub-set-theme! "diff.plus" '(#f #f))
(check-equal? "configured colours reset"
              (row-styles)
              (list (list (list text-fg red-tint) (list red red-tint 'bold))
                    (list (list text-fg green-tint) (list green green-tint 'bold))))

;; Named colours have no RGB values to mix
(define default-green-tint '(18 56 38))
(stub-set-theme! "diff.plus" '(green #f))
(check-equal? "named diff colour uses the built-in tint"
              (cadr (row-styles))
              (list (list text-fg default-green-tint) (list 'green default-green-tint 'bold)))
(stub-set-theme! "diff.plus" '(#f #f))
(stub-set-theme! "ui.popup" '(#f black))
(check-equal? "named background uses the built-in tint"
              (cadr (row-styles))
              (list (list text-fg default-green-tint) (list green default-green-tint 'bold)))
(stub-set-theme! "ui.popup" (list #f popup-bg))

(stub-set-theme! "ui.popup" '(#f #f))
(check-equal? "popup falls back to ui.background"
              (style->bg (list-ref (car (drawn-at 17 (draw-sample))) 2))
              '(30 30 46))
(stub-set-theme! "ui.popup" (list #f popup-bg))

(check-equal? "offset-rect"
              (map (lambda (d) (list (- (car d) 3) (- (cadr d) 2) (list-ref d 2)))
                   (draw (diff-make-view sample #f) 3 2 100 40))
              (map (lambda (d) (list (car d) (cadr d) (list-ref d 2))) drawn))

;; Syntax highlighting. "constant.numeric" has no colour in the theme, so the
;; number gets the colour of the outer "constant" scope.
(stub-set-theme! "keyword" '((1 1 1) #f))
(stub-set-theme! "constant" '((2 2 2) #f))
(define highlighted
  (DiffHunk "@@ -1 +1 @@"
            (list (DiffLine 'context
                            "let\tx = 1"
                            (list (list "let" '("keyword"))
                                  (list "\tx = " '())
                                  (list "1" '("constant" "constant.numeric")))))))
;; Tabs are 4 columns, so the text is 12 wide and the popup is 20x3 at (40, 18)
(check-equal? "spans are coloured by their innermost scope with a colour"
              (drawn-at 19 (draw (diff-make-view highlighted #f) 0 0 100 40))
              (list (list 41 "  let    x = 1" plain)
                    (list 43 "let" (list '(1 1 1) popup-bg))
                    (list 54 "1" (list '(2 2 2) popup-bg))))

;; Scrolled 2 columns, with 6 columns of code shown: only the "t" of "let"
(define highlighted-row (car (DiffView-rows (diff-make-view highlighted #f))))
(check-equal? "spans are cut to the visible columns"
              (begin
                (stub-reset-drawing!)
                (diff-draw-spans highlighted-row 'frame 0 0 2 8 plain)
                (stub-drawn))
              (list (list 2 0 "t" (list '(1 1 1) popup-bg))))

(check-equal? "added rows keep syntax colours on their tint"
              (begin
                (stub-reset-drawing!)
                (diff-draw-row (DiffRow 'add "+ " "let" (list (list 0 3 "let" '("keyword"))))
                               'frame 0 0 0 20 plain)
                (map (lambda (d) (list (car d) (trim-end (list-ref d 2)) (list-ref d 3))) (stub-drawn)))
              (list (list 0 "+ let" (list text-fg green-tint))
                    (list 2 "let" (list '(1 1 1) green-tint))
                    (list 0 "+" (list green green-tint 'bold))))

(check-equal? "a scope with no colour anywhere draws nothing"
              (begin
                (stub-reset-drawing!)
                (diff-draw-spans (DiffRow 'context "  " "x" (list (list 0 1 "x" '("tag"))))
                                 'frame 0 0 0 20 plain)
                (stub-drawn))
              '())

;; The anchor is in screen coordinates, so the popup stays in place when the
;; area is offset
(define (frame-at view x y)
  (draw view x y 100 40)
  (map car (stub-cleared)))
(check-equal? "below the cursor" (frame-at (diff-make-view sample '(12 5)) 0 0) '((12 6 31 7)))
(check-equal? "below the cursor in an offset area"
              (frame-at (diff-make-view sample '(12 5)) 3 2)
              '((12 6 31 7)))

;; Scrolling: 50 rows. At 100x20 the popup shows 16 rows, starting at y 2, and
;; 86 columns of code after a 2-column prefix.
(define long-hunk
  (DiffHunk "@@ -1,50 +1,50 @@"
            (map (lambda (n)
                   (DiffLine (if (= n 2) 'add 'context) (if (= n 1) (make-string 200 #\x) "y") '()))
                 (range 1 51))))
(define (long-view)
  (define view (diff-make-view long-hunk #f))
  (draw view 0 0 100 20)
  view)

(define view (long-view))
(define (top-after event) (list (press view event) (DiffView-top view)))
(define (left-after event) (list (press view event) (DiffView-left view)))
(check-equal? "keys vertical"
              (list (top-after (char #\j)) (top-after (key 'down)) (top-after (char #\k))
                    (top-after (key 'up)) (top-after (key 'up)))
              '((consume 1) (consume 2) (consume 1) (consume 0) (consume 0)))
(check-equal? "keys half page"
              (list (top-after (ctrl #\d)) (top-after (ctrl #\d)) (top-after (ctrl #\u)))
              '((consume 8) (consume 16) (consume 8)))
(check-equal? "keys sideways"
              (list (left-after (char #\l)) (left-after (key 'right)) (left-after (char #\h))
                    (left-after (key 'left)) (left-after (key 'left)))
              '((consume 4) (consume 8) (consume 4) (consume 0) (consume 0)))
(press-times view (char #\j) 100)
(press-times view (char #\l) 100)
(check-equal? "keys limits" (list (DiffView-top view) (DiffView-left view)) '(34 114))

(define sideways (long-view))
(press sideways (char #\l))
(check-equal? "only code scrolls sideways, not signs"
              (map (lambda (d) (trim-end (list-ref d 2)))
                   (filter (lambda (d) (= (cadr d) 3)) (draw sideways 0 0 100 20)))
              (list "+" "+"))

(draw view 0 0 100 40)
(check-equal? "resize" (list (DiffView-page view) (DiffView-max-top view) (DiffView-top view)) '(34 16 16))

(define tiny (diff-make-view sample #f))
(check-equal? "tiny"
              (list (draw tiny 0 0 10 4) (stub-blocks) (stub-cleared)
                    (press tiny (char #\q)) (press tiny (key 'escape)))
              '(() () () close close))

(define other (long-view))
(check-equal? "close-and-other"
              (list (press other (char #\q)) (press other (key 'escape))
                    (press other (char #\x)) (press other (ctrl #\q))
                    (press other (char #\d)) (press other (char #\u)) (press other (ctrl #\j))
                    (DiffView-top other)
                    (press other (hash 'focus? #t)))
              '(close close consume consume consume consume consume 0 ignore))

;; Otherwise they reach the editor, and a paste would change the file
(check-equal? "paste and mouse don't reach the editor"
              (list (press other (hash 'paste? #t)) (press other (hash 'mouse? #t)))
              '(consume consume))

;; The command, using the real library and a real repository
(define repo (string-append (env-var "DIFF_TEST_DIR") "/repo"))
(define setup
  (Ok->value
   (spawn-process
    (command "sh"
             (list "-c"
                   (string-append "mkdir \"$1\" && cd \"$1\" && git init -q"
                                  " && git config user.name test"
                                  " && git config user.email test@example.invalid"
                                  " && git config commit.gpgsign false"
                                  " && seq 1 30 > a.txt && git add . && git commit -qm init")
                   "sh"
                   repo)))))
(check-equal? "command setup" (Ok->value (wait setup)) 0)

(define live
  (apply string-append
         (map (lambda (n) (if (= n 5) "five\n" (string-append (int->string n) "\n"))) (range 1 31))))

(define (run-command path text line)
  (stub-reset-messages!)
  (stub-set-document! path text)
  (stub-set-line! line)
  (show-diff-change)
  (list (map car (stub-components)) (stub-messages)))

(define repo-file (string-append repo "/a.txt"))
(check-equal? "command-opens" (run-command repo-file live 4) '(("show-diff-change") ()))

;; From a real diff to the rows on screen
(define opened (list-ref (car (stub-components)) 1))
(define opened-rows
  (filter (lambda (d) (= (car d) 41)) (draw opened 0 0 100 40)))
(check-equal? "real diff is drawn"
              (map (lambda (d) (list (trim-end (list-ref d 2)) (list-ref d 3))) opened-rows)
              (list (list "  2" plain)
                    (list "  3" plain)
                    (list "  4" plain)
                    (list "- 5" (list text-fg red-tint))
                    (list "-" (list red red-tint 'bold))
                    (list "+ five" (list text-fg green-tint))
                    (list "+" (list green green-tint 'bold))
                    (list "  6" plain)
                    (list "  7" plain)
                    (list "  8" plain)))
(check-equal? "real diff has the right kinds"
              (map DiffRow-kind (DiffView-rows opened))
              '(context context context del add context context context))

;; The popup starts on the diff signs, the last column of the default gutters,
;; on the cursor's row. live has 30 lines, so the gutter is 2 + 3 + 2 wide.
(define (opened-anchor)
  (run-command repo-file live 4)
  (DiffView-anchor (list-ref (car (stub-components)) 1)))
(stub-set-cursor! (position 5 12))
(stub-set-view-area! (area 7 0 50 40))
(check-equal? "command anchors to the diff signs and cursor row" (opened-anchor) '(13 5))
(stub-set-view-area! #f)
(check-equal? "command anchors to the screen without a view area" (opened-anchor) '(6 5))
(stub-set-cursor! #f)
(check-equal? "command centres without a visible cursor" (opened-anchor) #f)

;; The library sends each line's pieces as (text scopes). Whether there are any
;; depends on the grammars installed, so this only checks their shape.
(stub-set-language! "rust")
(run-command repo-file live 4)
(define (piece-ok? piece) (and (string? (car piece)) (list? (cadr piece))))
(check-equal? "command passes the language and gets pieces"
              (map (lambda (line)
                     (define pieces (DiffLine-pieces line))
                     (or (null? pieces)
                         (and (null? (filter (lambda (piece) (not (piece-ok? piece))) pieces))
                              (equal? (apply string-append (map car pieces)) (DiffLine-text line)))))
                   (DiffHunk-lines
                    (cadr (diff-load repo-file live 4 "rust"))))
              '(#t #t #t #t #t #t #t #t))
(stub-set-language! #f)

(check-equal? "command-messages no file" (run-command #f "" 0) '(() ((status "Buffer has no file"))))
(check-equal? "command-messages no change"
              (run-command repo-file live 19)
              '(() ((status "No change at cursor"))))

;; The cursor can be on the empty line after the final newline
(define shorter (string-append (apply string-append
                                      (map (lambda (n) (string-append (int->string n) "\n"))
                                           (range 1 30)))))
(check-equal? "command-opens after the last line" (run-command repo-file shorter 29) '(("show-diff-change") ()))

(define failed (run-command (string-append repo "/missing.txt") "x\n" 0))
(check-equal? "command-messages error"
              (list (car failed)
                    (car (car (cadr failed)))
                    (starts-with? (cadr (car (cadr failed))) "diff.hx: Couldn't get this file from HEAD"))
              '(() error #t))
