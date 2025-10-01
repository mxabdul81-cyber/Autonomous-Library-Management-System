;; book-tracking-system
;; RFID-based automated check-in/out with real-time inventory management

(define-constant contract-owner tx-sender)

;; Error codes
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-ALREADY-EXISTS (err u101))
(define-constant ERR-NOT-FOUND (err u102))
(define-constant ERR-BOOK-NOT-AVAILABLE (err u103))
(define-constant ERR-BOOK-ALREADY-RETURNED (err u104))
(define-constant ERR-INVALID-RFID (err u105))
(define-constant ERR-OVERDUE-BOOK (err u106))
(define-constant ERR-INSUFFICIENT-BALANCE (err u107))

;; Constants
(define-constant DAYS-TO-BLOCK-HEIGHT u144) ;; Approximate blocks per day
(define-constant MAX-BORROW-PERIOD u2016) ;; 14 days in blocks
(define-constant FINE-PER-BLOCK u1) ;; Fine amount per block overdue
(define-constant MAX-BOOKS-PER-USER u10)

;; Data structures
(define-map books
    { book-id: uint }
    {
        title: (string-ascii 100),
        author: (string-ascii 100),
        isbn: (string-ascii 20),
        genre: (string-ascii 50),
        rfid-tag: (string-ascii 50),
        is-available: bool,
        total-copies: uint,
        available-copies: uint,
        location: (string-ascii 100),
        added-at: uint
    }
)

(define-map borrowing-records
    { record-id: uint }
    {
        book-id: uint,
        borrower: principal,
        borrowed-at: uint,
        due-date: uint,
        returned-at: (optional uint),
        fine-amount: uint,
        is-returned: bool
    }
)

(define-map user-borrowing-stats
    { user: principal }
    {
        total-borrowed: uint,
        current-borrowed: uint,
        total-fines: uint,
        books-overdue: uint,
        reputation-score: uint
    }
)

(define-map rfid-to-book
    { rfid-tag: (string-ascii 50) }
    { book-id: uint }
)

(define-map user-balances
    { user: principal }
    { balance: uint }
)

;; Data variables
(define-data-var next-book-id uint u1)
(define-data-var next-record-id uint u1)
(define-data-var total-books uint u0)
(define-data-var total-active-loans uint u0)

;; Public functions

;; Register a new book in the system
(define-public (register-book 
    (title (string-ascii 100))
    (author (string-ascii 100))
    (isbn (string-ascii 20))
    (genre (string-ascii 50))
    (rfid-tag (string-ascii 50))
    (copies uint)
    (location (string-ascii 100))
)
    (let
        (
            (book-id (var-get next-book-id))
        )
        ;; Check if RFID tag already exists
        (asserts! (is-none (map-get? rfid-to-book { rfid-tag: rfid-tag })) ERR-ALREADY-EXISTS)
        
        ;; Register the book
        (map-set books
            { book-id: book-id }
            {
                title: title,
                author: author,
                isbn: isbn,
                genre: genre,
                rfid-tag: rfid-tag,
                is-available: true,
                total-copies: copies,
                available-copies: copies,
                location: location,
                added-at: stacks-block-height
            }
        )
        
        ;; Map RFID to book ID
        (map-set rfid-to-book
            { rfid-tag: rfid-tag }
            { book-id: book-id }
        )
        
        ;; Update counters
        (var-set next-book-id (+ book-id u1))
        (var-set total-books (+ (var-get total-books) copies))
        
        (ok book-id)
    )
)

;; Check out a book using RFID
(define-public (check-out-book-rfid (rfid-tag (string-ascii 50)) (borrower principal))
    (let
        (
            (book-lookup (map-get? rfid-to-book { rfid-tag: rfid-tag }))
        )
        (match book-lookup
            book-info (check-out-book (get book-id book-info) borrower)
            ERR-INVALID-RFID
        )
    )
)

;; Check out a book by ID
(define-public (check-out-book (book-id uint) (borrower principal))
    (let
        (
            (book-info (unwrap! (map-get? books { book-id: book-id }) ERR-NOT-FOUND))
            (user-stats (default-to 
                { total-borrowed: u0, current-borrowed: u0, total-fines: u0, books-overdue: u0, reputation-score: u100 }
                (map-get? user-borrowing-stats { user: borrower })
            ))
            (record-id (var-get next-record-id))
            (due-date (+ stacks-block-height MAX-BORROW-PERIOD))
        )
        ;; Check if book is available
        (asserts! (> (get available-copies book-info) u0) ERR-BOOK-NOT-AVAILABLE)
        ;; Check if user hasn't exceeded borrowing limit
        (asserts! (< (get current-borrowed user-stats) MAX-BOOKS-PER-USER) ERR-NOT-AUTHORIZED)
        
        ;; Update book availability
        (map-set books
            { book-id: book-id }
            (merge book-info {
                available-copies: (- (get available-copies book-info) u1),
                is-available: (> (- (get available-copies book-info) u1) u0)
            })
        )
        
        ;; Create borrowing record
        (map-set borrowing-records
            { record-id: record-id }
            {
                book-id: book-id,
                borrower: borrower,
                borrowed-at: stacks-block-height,
                due-date: due-date,
                returned-at: none,
                fine-amount: u0,
                is-returned: false
            }
        )
        
        ;; Update user stats
        (map-set user-borrowing-stats
            { user: borrower }
            (merge user-stats {
                total-borrowed: (+ (get total-borrowed user-stats) u1),
                current-borrowed: (+ (get current-borrowed user-stats) u1)
            })
        )
        
        ;; Update counters
        (var-set next-record-id (+ record-id u1))
        (var-set total-active-loans (+ (var-get total-active-loans) u1))
        
        (ok record-id)
    )
)

;; Check in a book using RFID
(define-public (check-in-book-rfid (rfid-tag (string-ascii 50)) (borrower principal))
    (let
        (
            (book-lookup (map-get? rfid-to-book { rfid-tag: rfid-tag }))
        )
        (match book-lookup
            book-info (check-in-book (get book-id book-info) borrower)
            ERR-INVALID-RFID
        )
    )
)

;; Check in a book by ID
(define-public (check-in-book (book-id uint) (borrower principal))
    (let
        (
            (book-info (unwrap! (map-get? books { book-id: book-id }) ERR-NOT-FOUND))
            (active-record (find-active-borrowing-record book-id borrower))
        )
        (match active-record
            record-id (return-book record-id)
            ERR-NOT-FOUND
        )
    )
)

;; Calculate and pay fine for overdue book
(define-public (pay-fine (record-id uint))
    (let
        (
            (record (unwrap! (map-get? borrowing-records { record-id: record-id }) ERR-NOT-FOUND))
            (fine-amount (calculate-fine-amount record-id))
            (user-balance (default-to u0 (get balance (map-get? user-balances { user: (get borrower record) }))))
        )
        ;; Check if user has sufficient balance
        (asserts! (>= user-balance fine-amount) ERR-INSUFFICIENT-BALANCE)
        
        ;; Deduct fine from user balance
        (map-set user-balances
            { user: (get borrower record) }
            { balance: (- user-balance fine-amount) }
        )
        
        ;; Update record with fine payment
        (map-set borrowing-records
            { record-id: record-id }
            (merge record { fine-amount: fine-amount })
        )
        
        (ok fine-amount)
    )
)

;; Add balance to user account
(define-public (add-balance (amount uint))
    (let
        (
            (current-balance (default-to u0 (get balance (map-get? user-balances { user: tx-sender }))))
        )
        (map-set user-balances
            { user: tx-sender }
            { balance: (+ current-balance amount) }
        )
        (ok (+ current-balance amount))
    )
)

;; Update RFID tag for a book
(define-public (update-rfid-tag (book-id uint) (new-rfid-tag (string-ascii 50)))
    (let
        (
            (book-info (unwrap! (map-get? books { book-id: book-id }) ERR-NOT-FOUND))
            (old-rfid-tag (get rfid-tag book-info))
        )
        ;; Only contract owner can update RFID tags
        (asserts! (is-eq tx-sender contract-owner) ERR-NOT-AUTHORIZED)
        ;; Check if new RFID tag already exists
        (asserts! (is-none (map-get? rfid-to-book { rfid-tag: new-rfid-tag })) ERR-ALREADY-EXISTS)
        
        ;; Remove old RFID mapping
        (map-delete rfid-to-book { rfid-tag: old-rfid-tag })
        
        ;; Update book with new RFID tag
        (map-set books
            { book-id: book-id }
            (merge book-info { rfid-tag: new-rfid-tag })
        )
        
        ;; Add new RFID mapping
        (map-set rfid-to-book
            { rfid-tag: new-rfid-tag }
            { book-id: book-id }
        )
        
        (ok true)
    )
)

;; Read-only functions

;; Get book information by ID
(define-read-only (get-book (book-id uint))
    (map-get? books { book-id: book-id })
)

;; Get book information by RFID tag
(define-read-only (get-book-by-rfid (rfid-tag (string-ascii 50)))
    (match (map-get? rfid-to-book { rfid-tag: rfid-tag })
        book-ref (map-get? books { book-id: (get book-id book-ref) })
        none
    )
)

;; Get borrowing record
(define-read-only (get-borrowing-record (record-id uint))
    (map-get? borrowing-records { record-id: record-id })
)

;; Get user borrowing statistics
(define-read-only (get-user-stats (user principal))
    (map-get? user-borrowing-stats { user: user })
)

;; Get user balance
(define-read-only (get-user-balance (user principal))
    (default-to u0 (get balance (map-get? user-balances { user: user })))
)

;; Calculate fine amount for a borrowing record
(define-read-only (calculate-fine-amount (record-id uint))
    (match (map-get? borrowing-records { record-id: record-id })
        record
        (if (> stacks-block-height (get due-date record))
            (* (- stacks-block-height (get due-date record)) FINE-PER-BLOCK)
            u0
        )
        u0
    )
)

;; Check if book is overdue
(define-read-only (is-book-overdue (record-id uint))
    (match (map-get? borrowing-records { record-id: record-id })
        record
        (and 
            (not (get is-returned record))
            (> stacks-block-height (get due-date record))
        )
        false
    )
)

;; Get total statistics
(define-read-only (get-total-stats)
    {
        total-books: (var-get total-books),
        total-active-loans: (var-get total-active-loans),
        next-book-id: (var-get next-book-id),
        next-record-id: (var-get next-record-id)
    }
)

;; Private functions

;; Find active borrowing record for a book and user
(define-private (find-active-borrowing-record (book-id uint) (borrower principal))
    ;; This is a simplified version - in a real implementation, you might need 
    ;; to iterate through records or maintain additional mappings
    (let
        (
            (record-id (- (var-get next-record-id) u1))
        )
        ;; Check the most recent records (simplified approach)
        (if (and 
            (is-some (map-get? borrowing-records { record-id: record-id }))
            (let
                ((record (unwrap-panic (map-get? borrowing-records { record-id: record-id }))))
                (and
                    (is-eq (get book-id record) book-id)
                    (is-eq (get borrower record) borrower)
                    (not (get is-returned record))
                )
            )
        )
        (some record-id)
        none
        )
    )
)

;; Return a book and update all relevant records
(define-private (return-book (record-id uint))
    (let
        (
            (record (unwrap! (map-get? borrowing-records { record-id: record-id }) ERR-NOT-FOUND))
            (book-info (unwrap! (map-get? books { book-id: (get book-id record) }) ERR-NOT-FOUND))
            (user-stats (unwrap! (map-get? user-borrowing-stats { user: (get borrower record) }) ERR-NOT-FOUND))
            (is-overdue (> stacks-block-height (get due-date record)))
            (fine-amount (if is-overdue (calculate-fine-amount record-id) u0))
        )
        ;; Check if book is already returned
        (asserts! (not (get is-returned record)) ERR-BOOK-ALREADY-RETURNED)
        
        ;; Update borrowing record
        (map-set borrowing-records
            { record-id: record-id }
            (merge record {
                returned-at: (some stacks-block-height),
                is-returned: true,
                fine-amount: fine-amount
            })
        )
        
        ;; Update book availability
        (map-set books
            { book-id: (get book-id record) }
            (merge book-info {
                available-copies: (+ (get available-copies book-info) u1),
                is-available: true
            })
        )
        
        ;; Update user statistics
        (map-set user-borrowing-stats
            { user: (get borrower record) }
            (merge user-stats {
                current-borrowed: (- (get current-borrowed user-stats) u1),
                total-fines: (+ (get total-fines user-stats) fine-amount),
                books-overdue: (if is-overdue 
                    (+ (get books-overdue user-stats) u1)
                    (get books-overdue user-stats)
                )
            })
        )
        
        ;; Update total active loans
        (var-set total-active-loans (- (var-get total-active-loans) u1))
        
        (ok true)
    )
)
