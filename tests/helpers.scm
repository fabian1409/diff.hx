;; Shared by the Steel tests. run.sh puts this before each test file.

;; The theme the tests draw with
(define popup-bg '(10 10 10))
(stub-set-theme! "ui.popup" (list #f popup-bg))
(stub-set-theme! "ui.text" '((200 200 200) #f))
(stub-set-theme! "ui.background" '(#f (30 30 46)))
(define text-fg '(200 200 200))
(define plain (list text-fg popup-bg))
;; The default added and removed colours, and 25% of each mixed into popup-bg
(define red '(224 108 117))
(define green '(152 195 121))
(define red-tint '(63 34 36))
(define green-tint '(45 56 37))

(define (key name) (hash 'key? #t 'char #f 'mod 0 'key name))
(define (char ch) (hash 'key? #t 'char ch 'mod 0 'key #f))
(define (ctrl ch) (hash 'key? #t 'char ch 'mod 2 'key #f))

;; Each string drawn on row y, as (x trimmed-text style)
(define (drawn-at y drawn)
  (map (lambda (d) (list (car d) (trim-end (list-ref d 2)) (list-ref d 3)))
       (filter (lambda (d) (= (cadr d) y)) drawn)))

;; Makes a git repository at repo with one commit. files is a shell command that
;; creates the files to commit. Returns the exit code.
(define repo (string-append (env-var "DIFF_TEST_DIR") "/repo"))
(define (make-repo! files)
  (define setup
    (Ok->value
     (spawn-process
      (command "sh"
               (list "-c"
                     (string-append "mkdir \"$1\" && cd \"$1\" && git init -q"
                                    " && git config user.name test"
                                    " && git config user.email test@example.invalid"
                                    " && git config commit.gpgsign false"
                                    " && "
                                    files
                                    " && git add . && git commit -qm init")
                     "sh"
                     repo)))))
  (Ok->value (wait setup)))
