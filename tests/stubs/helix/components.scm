;; Stand-ins for helix/components.scm, used only by the tests.
;; Areas are (x y w h), styles are (fg bg) or (fg bg bold), and RGB colours are (r g b).
(provide area area-x area-y area-width area-height
         position position-row position-col
         Color/rgb Color-red Color-green Color-blue
         style->fg style->bg style-fg style-bg style-with-bold theme-scope-ref
         make-block block/render buffer/clear-with frame-set-string! new-component!
         paste-event? mouse-event? key-event? key-event-char key-event-modifier key-modifier-ctrl
         key-event-escape? key-event-up? key-event-down? key-event-left? key-event-right?
         event-result/consume event-result/ignore event-result/close
         stub-set-theme! stub-drawn stub-blocks stub-cleared stub-reset-drawing!)

(define (area x y w h) (list x y w h))
(define (area-x a) (list-ref a 0))
(define (area-y a) (list-ref a 1))
(define (area-width a) (list-ref a 2))
(define (area-height a) (list-ref a 3))

(define (position row col) (list row col))
(define (position-row p) (list-ref p 0))
(define (position-col p) (list-ref p 1))

(define (Color/rgb r g b) (list r g b))
;; Named colours are symbols, which have no RGB values
(define (Color-red color) (and (list? color) (list-ref color 0)))
(define (Color-green color) (and (list? color) (list-ref color 1)))
(define (Color-blue color) (and (list? color) (list-ref color 2)))

(define (style->fg style) (list-ref style 0))
(define (style->bg style) (list-ref style 1))
(define (style-fg style color) (list color (list-ref style 1)))
(define (style-bg style color) (list (list-ref style 0) color))
(define (style-with-bold style) (append style '(bold)))

(define *theme* (hash))
(define (stub-set-theme! scope style) (set! *theme* (hash-insert *theme* scope style)))
(define (theme-scope-ref scope) (or (hash-try-get *theme* scope) (list #f #f)))

(define *drawn* '())
(define *blocks* '())
(define *cleared* '())
(define (stub-drawn) (reverse *drawn*))
(define (stub-blocks) (reverse *blocks*))
(define (stub-cleared) (reverse *cleared*))
(define (stub-reset-drawing!)
  (set! *drawn* '())
  (set! *blocks* '())
  (set! *cleared* '()))

(define (make-block style border-style borders border-type)
  (list style border-style borders border-type))
(define (block/render frame rect block) (set! *blocks* (cons (list rect block) *blocks*)))
(define (buffer/clear-with frame rect style) (set! *cleared* (cons (list rect style) *cleared*)))
(define (frame-set-string! frame x y text style)
  (set! *drawn* (cons (list x y text style) *drawn*)))
(define (new-component! name state render functions) (list name state render functions))

(define key-modifier-ctrl 2)
(define (paste-event? event) (equal? (hash-try-get event 'paste?) #t))
(define (mouse-event? event) (equal? (hash-try-get event 'mouse?) #t))
(define (key-event? event) (equal? (hash-try-get event 'key?) #t))
(define (key-event-char event) (hash-try-get event 'char))
(define (key-event-modifier event) (hash-try-get event 'mod))
(define (named-key? event name) (equal? (hash-try-get event 'key) name))
(define (key-event-escape? event) (named-key? event 'escape))
(define (key-event-up? event) (named-key? event 'up))
(define (key-event-down? event) (named-key? event 'down))
(define (key-event-left? event) (named-key? event 'left))
(define (key-event-right? event) (named-key? event 'right))

(define event-result/consume 'consume)
(define event-result/ignore 'ignore)
(define event-result/close 'close)
