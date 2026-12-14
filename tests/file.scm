;; The whole-file view, :show-diff-file

;; Lines from..to, one number per line
(define (seq-text from to)
  (apply string-append (map (lambda (n) (string-append (int->string n) "\n")) (range from (+ to 1)))))

;; A real repository, for the library and the command. The tag old is an
;; earlier commit, with only lines 1-10 of a.txt and no b.txt.
(check-equal? "file setup"
              (make-repo! (string-append "seq 1 10 > a.txt && git add . && git commit -qm old"
                                         " && git tag old"
                                         " && seq 1 30 > a.txt && printf 'a\\nb\\nc\\n' > b.txt"))
              0)

;; Loading every line from the library
(define b-file (string-append repo "/b.txt"))
(check-equal? "load-file kinds and numbers"
              (map (lambda (l) (list (DiffLine-kind l) (DiffLine-old l) (DiffLine-new l)))
                   (cadr (diff-load-file b-file "a\nB\nc\nd\n" "")))
              '((context 1 1) (del 2 #f) (add #f 2) (context 3 3) (add #f 4)))
(check-equal? "load-file no changes" (diff-load-file b-file "a\nb\nc\n" "") '(ok #f))
(check-equal? "load-file error"
              (car (diff-load-file (string-append repo "/missing.txt") "x\n" ""))
              'error)
(check-equal? "load-file from a revision"
              (map DiffLine-kind (cadr (diff-load-file b-file "a\nB\nc\n" "" "HEAD")))
              '(context del add context))
(check-equal? "load-file from a revision without changes"
              (diff-load-file (string-append repo "/a.txt") (seq-text 1 10) "" "old")
              '(ok #f))
(check-equal? "load-file from a revision without the file"
              (diff-load-file b-file "a\n" "" "old")
              '(error "This file isn't in old"))

;; ---------------------------------------------------------------------------
;; The view

(stub-set-theme! "ui.linenr" '((90 90 90) #f))
(define linenr '(90 90 90))

;; Draws view with Helix's focused view at view-area, or with no view if #f
(define (file-draw view-area view x y w h)
  (stub-set-view-area! view-area)
  (stub-reset-drawing!)
  (diff-file-render view (area x y w h) 'frame)
  (stub-set-view-area! #f)
  (stub-drawn))

(define file-lines
  (list (DiffLine 'context "one" '() 1 1)
        (DiffLine 'del "two" '() 2 #f)
        (DiffLine 'add "TWO" '() #f 2)
        (DiffLine 'context "three" '() 3 3)
        (DiffLine 'meta "\\ No newline at end of file" '() #f #f)))
(define file-drawn (file-draw (area 10 0 50 30) (diff-make-file-view file-lines) 0 0 100 40))

(check-equal? "file gutter" (diff-file-gutter 12 #f 3 4) " 12      ")
(check-equal? "file rows text"
              (map (lambda (y) (list-ref (car (drawn-at y file-drawn)) 1)) '(0 1 2 3 4))
              '("  1   1   one" "  2     - two" "      2 + TWO" "  3   3   three"
                "          \\ No newline at end of file"))
(check-equal? "file fills the view area above its status line"
              (list (map car (stub-cleared)) (stub-blocks))
              '(((10 0 50 29)) ()))
(check-equal? "file removed row: tint, gutter colour, bold sign"
              (drawn-at 1 file-drawn)
              (list (list 10 "  2     - two" (list text-fg red-tint))
                    (list 10 "  2" (list linenr red-tint))
                    (list 18 "-" (list red red-tint 'bold))))
(check-equal? "file context row gutter colour"
              (drawn-at 0 file-drawn)
              (list (list 10 "  1   1   one" plain)
                    (list 10 "  1   1" (list linenr popup-bg))))
(check-equal? "file meta row's blank gutter isn't drawn again"
              (drawn-at 4 file-drawn)
              (list (list 10 "          \\ No newline at end of file" plain)))
;; Both columns widen to 4 for 1000, so every sign is in column 10 and every
;; line's text starts in column 12
(define wide-drawn
  (file-draw #f
             (diff-make-file-view (list (DiffLine 'context "a" '() 99 99)
                                        (DiffLine 'del "b" '() 1000 #f)
                                        (DiffLine 'add "c" '() #f 1000)))
             0 0 100 40))
(check-equal? "file gutter widens past 999 and keeps rows aligned"
              (map (lambda (y) (list-ref (car (drawn-at y wide-drawn)) 1)) '(0 1 2))
              '("  99   99   a" "1000      - b" "     1000 + c"))
(check-equal? "file area is cut to the screen"
              (list (diff-file-area (area 90 0 50 30) (area 0 0 100 40))
                    (diff-file-area #f (area 3 2 100 40))
                    (diff-file-area (area 0 0 10 1) (area 0 0 100 40)))
              '((90 0 10 29) (3 2 100 39) (0 0 10 0)))

;; 50 lines, the first 200 columns wide. The gutter is 3 + 1 + 3 + 1 wide and
;; the sign 2, so 90 columns of code fit in 100.
(define long-lines
  (map (lambda (n) (DiffLine 'context (if (= n 1) (make-string 200 #\x) "y") '() n n))
       (range 1 51)))
(define long-view (diff-make-file-view long-lines))
(file-draw (area 0 0 100 21) long-view 0 0 100 40)
(define (press event) (diff-handle-event long-view event))
(check-equal? "file scrolling limits"
              (list (DiffView-page long-view) (DiffView-max-top long-view) (DiffView-max-left long-view))
              '(20 30 110))
(check-equal? "file scrolling half pages"
              (map (lambda (event) (press event) (DiffView-top long-view))
                   (list (ctrl #\d) (ctrl #\d) (ctrl #\u)))
              '(10 20 10))
(check-equal? "file closes" (list (press (char #\q)) (press (key 'escape))) '(close close))
(check-equal? "file ge and gg jump to the end and the start"
              (map (lambda (event) (press event) (DiffView-top long-view))
                   (list (char #\g) (char #\e) (char #\g) (char #\g)))
              '(10 30 30 0))

(define sideways (diff-make-file-view long-lines))
(file-draw (area 0 0 100 21) sideways 0 0 100 40)
(diff-handle-event sideways (char #\l))
(check-equal? "file gutter stays when scrolling sideways"
              (list-ref (car (drawn-at 1 (file-draw (area 0 0 100 21) sideways 0 0 100 40))) 1)
              "  2   2")

(define short (diff-make-file-view file-lines))
(file-draw (area 0 0 100 30) short 0 0 100 40)
(diff-handle-event short (ctrl #\d))
(check-equal? "file short does not scroll" (DiffView-top short) 0)

(check-equal? "file tiny draws nothing"
              (list (file-draw (area 0 0 100 1) (diff-make-file-view file-lines) 0 0 100 40)
                    (stub-cleared))
              '(() ()))

;; ---------------------------------------------------------------------------
;; The command

;; rev is the command's optional argument, or #f to leave it out
(define (run-file-command path text [rev #f])
  (stub-reset-messages!)
  (stub-set-document! path text)
  (if rev (show-diff-file rev) (show-diff-file))
  (list (map car (stub-components)) (stub-messages)))

(define a-file (string-append repo "/a.txt"))
;; 1..30, with 5 replaced by "five" and 20 removed: 30 old rows plus 1 added
(define a-live (string-append (seq-text 1 4) "five\n" (seq-text 6 19) (seq-text 21 30)))

(check-equal? "file command opens" (run-file-command a-file a-live) '(("show-diff-file") ()))
(check-equal? "file command has every row"
              (length (DiffView-rows (list-ref (car (stub-components)) 1)))
              31)
(check-equal? "file command draws the file view and uses the popup's keys"
              (let ([component (car (stub-components))])
                (list (equal? (list-ref component 2) diff-file-render)
                      (equal? (hash-ref (list-ref component 3) "handle_event") diff-handle-event)))
              '(#t #t))

;; The buffer's 0-based line 24 is new line 25, old line 26. Rows 0-3 are lines
;; 1-4, rows 4-5 the changed line 5 and row 20 the removed line 20, so it's row 26.
;; The buffer has 29 lines, so line 28 is the last row and 29 is past the end.
(check-equal? "file row of a buffer line"
              (let ([lines (cadr (diff-load-file a-file a-live ""))])
                (map (lambda (line) (diff-file-row lines line)) '(0 4 5 24 28 29)))
              '(0 5 6 26 30 31))

;; The cursor is on buffer line 24, on screen row 10 of a view starting at row
;; 2, so the view shows that line on row 10 too
(stub-set-view-area! (area 0 2 80 12))
(stub-set-cursor! (position 10 4))
(stub-set-line! 24)
(run-file-command a-file a-live)
(define kept (list-ref (car (stub-components)) 1))
(check-equal? "file opens with the cursor's line on the same row" (DiffView-top kept) 18)
(check-equal? "file draws the cursor's line on the same row"
              (list-ref (car (drawn-at 10 (file-draw (area 0 2 80 12) kept 0 0 80 40))) 1)
              " 26  25   26")

;; Line 0 on row 5 would need 3 rows above the first one
(stub-set-view-area! (area 0 2 80 12))
(stub-set-cursor! (position 5 4))
(stub-set-line! 0)
(run-file-command a-file a-live)
(check-equal? "file opens at the top when the line is near it"
              (DiffView-top (list-ref (car (stub-components)) 1))
              0)
(stub-set-cursor! #f)
(run-file-command a-file a-live)
(check-equal? "file opens at the top without a visible cursor"
              (DiffView-top (list-ref (car (stub-components)) 1))
              0)
(stub-set-view-area! #f)
(stub-set-line! 0)

(check-equal? "file command no changes"
              (run-file-command a-file (seq-text 1 30))
              '(() ((status "No changes in this file"))))
(check-equal? "file command no file" (run-file-command #f "") '(() ((status "Buffer has no file"))))
(define file-failed (run-file-command (string-append repo "/missing.txt") "x\n"))
(check-equal? "file command error"
              (list (car file-failed)
                    (car (car (cadr file-failed)))
                    (starts-with? (cadr (car (cadr file-failed))) "diff.hx: Couldn't get this file from HEAD"))
              '(() error #t))

;; ---------------------------------------------------------------------------
;; The command with a revision

;; old has lines 1-10, so 1-10 are unchanged and 11-30 added
(check-equal? "file command from a revision opens"
              (run-file-command a-file (seq-text 1 30) "old")
              '(("show-diff-file") ()))
(check-equal? "file command from a revision has the revision's lines"
              (map (lambda (row) (DiffRow-kind row))
                   (let ([rows (DiffView-rows (list-ref (car (stub-components)) 1))])
                     (list (list-ref rows 9) (list-ref rows 10) (list-ref rows 29))))
              '(context add add))
(check-equal? "file command from a revision without changes"
              (run-file-command a-file (seq-text 1 10) "old")
              '(() ((status "No changes in this file since old"))))
(check-equal? "file command from an unknown revision"
              (let ([failed (run-file-command a-file (seq-text 1 30) "no-such-branch")])
                (list (car failed)
                      (car (car (cadr failed)))
                      (starts-with? (cadr (car (cadr failed))) "diff.hx: Couldn't find no-such-branch")))
              '(() error #t))
