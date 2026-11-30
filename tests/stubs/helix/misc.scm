;; Stand-ins for helix/misc.scm, used only by the tests
(provide push-component! set-status! set-error!
         stub-components stub-messages stub-reset-messages!)

(define *components* '())
(define *messages* '())
(define (stub-components) (reverse *components*))
(define (stub-messages) (reverse *messages*))
(define (stub-reset-messages!)
  (set! *components* '())
  (set! *messages* '()))

(define (push-component! component) (set! *components* (cons component *components*)))
(define (set-status! message) (set! *messages* (cons (list 'status message) *messages*)))
(define (set-error! message) (set! *messages* (cons (list 'error message) *messages*)))
