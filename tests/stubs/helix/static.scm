;; Stand-ins for helix/static.scm, used only by the tests
(provide get-current-line-number stub-set-line!)

(define *line* 0)
(define (stub-set-line! line) (set! *line* line))
(define (get-current-line-number) *line*)
