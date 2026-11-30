(check-equal? "clean" (diff-clean "\ta\r") "    a")
(check-equal? "clean-control" (diff-clean (string #\a (integer->char 27) #\b)) "a?b")

(check-equal? "width" (diff-text-width "a漢🙂") 5)
(check-equal? "width-combining" (diff-text-width (string #\e (integer->char 769))) 1)

(check-equal? "width-emoji" (map diff-text-width '("✅" "❌" "⭐" "⚡" "🟢")) '(2 2 2 2 2))
(check-equal? "width-emoji-style" (diff-text-width (string (integer->char #x26A0) (integer->char #xFE0F))) 2)
(check-equal? "width-narrow-symbols" (map diff-text-width '("→" "✓" "│")) '(1 1 1))

(define accented (string #\e (integer->char 769) #\b))
(check-equal? "slice-pad" (diff-slice "abc" 1 4) "bc  ")
(check-equal? "slice-wide-left" (diff-slice "漢b" 1 3) " b ")
(check-equal? "slice-wide-right" (diff-slice "a漢" 0 2) "a ")
(check-equal? "slice-past-end" (diff-slice "abc" 9 2) "  ")
(check-equal? "slice-keeps-combining" (diff-slice accented 0 1) (substring accented 0 2))
(check-equal? "slice-drops-combining" (diff-slice accented 1 1) "b")

(check-equal? "prefix" (map diff-prefix '(add del context meta)) '("+ " "- " "  " "  "))

;; Without a cursor the popup is centred
(check-equal? "fits" (diff-geometry 100 40 50 10 #f) '(24 14 52 12))
(check-equal? "capped" (diff-geometry 100 40 500 500 #f) '(5 2 90 36))
(check-equal? "narrow-content" (diff-geometry 100 40 10 2 #f) '(40 18 20 4))
(check-equal? "tiny" (diff-geometry 10 4 50 10 #f) #f)
(check-equal? "too-short" (diff-geometry 100 3 50 10 #f) #f)

;; With an anchor at (left row) it starts at left, just below the cursor's row
(check-equal? "cursor below" (diff-geometry 100 40 50 10 '(30 5)) '(30 6 52 12))
(check-equal? "cursor at the right edge" (diff-geometry 100 40 50 10 '(80 5)) '(48 6 52 12))
(check-equal? "cursor wide content" (diff-geometry 100 40 500 10 '(30 5)) '(0 6 100 12))
(check-equal? "cursor narrow-content" (diff-geometry 100 40 10 2 '(30 5)) '(30 6 20 4))
(check-equal? "cursor above when it doesn't fit below"
              (diff-geometry 100 40 50 10 '(30 35))
              '(30 23 52 12))
(check-equal? "cursor below cut off when there's more room there"
              (diff-geometry 100 40 50 50 '(30 10))
              '(30 11 52 29))
(check-equal? "cursor above cut off when there's more room there"
              (diff-geometry 100 40 50 50 '(30 30))
              '(30 0 52 30))
(check-equal? "cursor too-short" (diff-geometry 100 3 50 10 '(0 1)) #f)

;; Helix's default gutters: 2 columns, the line numbers (at least 3), 2 columns
(check-equal? "gutter-width" (map diff-gutter-width '(0 9 999 1000 12345)) '(7 7 7 8 9))
;; The empty line after a final newline isn't numbered
(check-equal? "last-line"
              (map (lambda (text) (diff-last-line text text)) '("" "a" "a\n" "a\nb" "a\nb\n"))
              '(1 1 1 2 2))

(check-equal? "clamp"(list (diff-clamp 9 0 5) (diff-clamp 3 0 -2)) '(5 0))
(check-equal? "clamp-low" (list (diff-clamp -4 0 5) (diff-clamp 3 0 5)) '(0 3))
