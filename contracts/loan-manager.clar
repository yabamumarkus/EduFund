;; Loan Manager Contract
;; Core functionality for managing student loans and funding

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u100))
(define-constant ERR-NOT-FOUND (err u101))
(define-constant ERR-ALREADY-EXISTS (err u102))
(define-constant ERR-INVALID-AMOUNT (err u103))
(define-constant ERR-LOAN-NOT-ACTIVE (err u104))
(define-constant ERR-INSUFFICIENT-FUNDS (err u105))
(define-constant ERR-LOAN-ALREADY-FUNDED (err u106))
(define-constant ERR-INVALID-PARAMETERS (err u107))
(define-constant ERR-PAYMENT-TOO-LOW (err u108))

;; Data Variables
(define-data-var next-loan-id uint u1)
(define-data-var total-loans-created uint u0)
(define-data-var total-amount-funded uint u0)
(define-data-var platform-fee-rate uint u100) ;; 1% = 100 basis points
(define-data-var contract-admin principal tx-sender)

;; Data Maps
(define-map loans uint {
    borrower: principal,
    amount-requested: uint,
    amount-funded: uint,
    interest-rate: uint,
    term-months: uint,
    monthly-payment: uint,
    amount-repaid: uint,
    payments-made: uint,
    purpose: (string-ascii 200),
    institution: (string-ascii 100),
    status: (string-ascii 20),
    created-at: uint,
    funded-at: uint,
    due-date: uint,
    late-fees: uint
})

(define-map loan-funders uint (list 50 {
    funder: principal,
    amount: uint,
    funded-at: uint
}))

(define-map borrower-loans principal (list 10 uint))
(define-map lender-loans principal (list 100 uint))

(define-map payment-history uint (list 100 {
    payment-id: uint,
    amount: uint,
    interest-portion: uint,
    principal-portion: uint,
    late-fee: uint,
    payment-date: uint,
    remaining-balance: uint
}))

(define-map borrower-profiles principal {
    name: (string-ascii 100),
    email: (string-ascii 100),
    institution: (string-ascii 100),
    program: (string-ascii 100),
    graduation-year: uint,
    total-loans: uint,
    total-borrowed: uint,
    total-repaid: uint,
    credit-score: uint,
    default-count: uint,
    verification-status: (string-ascii 20)
})

(define-map lender-profiles principal {
    name: (string-ascii 100),
    total-loans-funded: uint,
    total-amount-lent: uint,
    total-earned: uint,
    active-loans: uint,
    default-losses: uint,
    rating: uint,
    joined-at: uint
})

;; Public Functions

;; Create borrower profile
(define-public (create-borrower-profile 
    (name (string-ascii 100))
    (email (string-ascii 100))
    (institution (string-ascii 100))
    (program (string-ascii 100))
    (graduation-year uint))
    (let ((caller tx-sender))
        (asserts! (is-none (map-get? borrower-profiles caller)) ERR-ALREADY-EXISTS)
        (asserts! (> (len name) u0) ERR-INVALID-PARAMETERS)
        (asserts! (> (len email) u0) ERR-INVALID-PARAMETERS)
        (asserts! (> graduation-year u2020) ERR-INVALID-PARAMETERS)
        
        (map-set borrower-profiles caller {
            name: name,
            email: email,
            institution: institution,
            program: program,
            graduation-year: graduation-year,
            total-loans: u0,
            total-borrowed: u0,
            total-repaid: u0,
            credit-score: u700,
            default-count: u0,
            verification-status: "unverified"
        })
        (ok true)
    )
)

;; Create lender profile
(define-public (create-lender-profile (name (string-ascii 100)))
    (let ((caller tx-sender))
        (asserts! (is-none (map-get? lender-profiles caller)) ERR-ALREADY-EXISTS)
        (asserts! (> (len name) u0) ERR-INVALID-PARAMETERS)
        
        (map-set lender-profiles caller {
            name: name,
            total-loans-funded: u0,
            total-amount-lent: u0,
            total-earned: u0,
            active-loans: u0,
            default-losses: u0,
            rating: u50,
            joined-at: stacks-block-height
        })
        (ok true)
    )
)

;; Create loan request
(define-public (create-loan-request 
    (amount-requested uint)
    (term-months uint)
    (max-interest-rate uint)
    (purpose (string-ascii 200))
    (institution (string-ascii 100)))
    (let ((caller tx-sender)
          (loan-id (var-get next-loan-id))
          (borrower-profile (unwrap! (map-get? borrower-profiles caller) ERR-NOT-FOUND)))
        
        (asserts! (> amount-requested u0) ERR-INVALID-AMOUNT)
        (asserts! (and (> term-months u0) (<= term-months u60)) ERR-INVALID-PARAMETERS)
        (asserts! (and (>= max-interest-rate u300) (<= max-interest-rate u2000)) ERR-INVALID-PARAMETERS)
        (asserts! (> (len purpose) u0) ERR-INVALID-PARAMETERS)
        
        ;; Create loan record
        (map-set loans loan-id {
            borrower: caller,
            amount-requested: amount-requested,
            amount-funded: u0,
            interest-rate: u0,
            term-months: term-months,
            monthly-payment: u0,
            amount-repaid: u0,
            payments-made: u0,
            purpose: purpose,
            institution: institution,
            status: "requested",
            created-at: stacks-block-height,
            funded-at: u0,
            due-date: u0,
            late-fees: u0
        })
        
        ;; Update borrower's loan list
        (let ((current-loans (default-to (list) (map-get? borrower-loans caller))))
            (map-set borrower-loans caller 
                (unwrap! (as-max-len? (append current-loans loan-id) u10) ERR-INVALID-PARAMETERS))
        )
        
        ;; Update counters
        (var-set next-loan-id (+ loan-id u1))
        (var-set total-loans-created (+ (var-get total-loans-created) u1))
        
        (ok loan-id)
    )
)

;; Fund a loan
(define-public (fund-loan (loan-id uint) (funding-amount uint))
    (let ((caller tx-sender)
          (loan (unwrap! (map-get? loans loan-id) ERR-NOT-FOUND))
          (lender-profile (unwrap! (map-get? lender-profiles caller) ERR-NOT-FOUND))
          (current-funders (default-to (list) (map-get? loan-funders loan-id)))
          (current-lender-loans (default-to (list) (map-get? lender-loans caller))))
        
        (asserts! (is-eq (get status loan) "requested") ERR-LOAN-NOT-ACTIVE)
        (asserts! (> funding-amount u0) ERR-INVALID-AMOUNT)
        (asserts! (<= (+ (get amount-funded loan) funding-amount) (get amount-requested loan)) ERR-INVALID-AMOUNT)
        
        ;; Calculate if loan will be fully funded
        (let ((new-total-funded (+ (get amount-funded loan) funding-amount))
              (fully-funded (>= new-total-funded (get amount-requested loan))))
            
            ;; Add funder to loan
            (let ((new-funder {funder: caller, amount: funding-amount, funded-at: stacks-block-height}))
                (map-set loan-funders loan-id 
                    (unwrap! (as-max-len? (append current-funders new-funder) u50) ERR-INVALID-PARAMETERS))
            )
            
            ;; Update loan status and funding
            (map-set loans loan-id 
                (merge loan {
                    amount-funded: new-total-funded,
                    status: (if fully-funded "active" "partially-funded"),
                    funded-at: (if fully-funded stacks-block-height (get funded-at loan)),
                    interest-rate: (if fully-funded u800 u0),
                    monthly-payment: (if fully-funded (calculate-monthly-payment (get amount-requested loan) u800 (get term-months loan)) u0),
                    due-date: (if fully-funded (+ stacks-block-height (* (get term-months loan) u144)) u0)
                }))
            
            ;; Update lender profile
            (map-set lender-profiles caller 
                (merge lender-profile {
                    total-loans-funded: (+ (get total-loans-funded lender-profile) u1),
                    total-amount-lent: (+ (get total-amount-lent lender-profile) funding-amount),
                    active-loans: (+ (get active-loans lender-profile) u1)
                }))
            
            ;; Add loan to lender's portfolio
            (map-set lender-loans caller 
                (unwrap! (as-max-len? (append current-lender-loans loan-id) u100) ERR-INVALID-PARAMETERS))
            
            ;; Update global statistics
            (var-set total-amount-funded (+ (var-get total-amount-funded) funding-amount))
            
            (ok fully-funded)
        )
    )
)

;; Make loan payment
(define-public (repay-loan (loan-id uint) (payment-amount uint))
    (let ((caller tx-sender)
          (loan (unwrap! (map-get? loans loan-id) ERR-NOT-FOUND))
          (borrower-profile (unwrap! (map-get? borrower-profiles caller) ERR-NOT-FOUND))
          (current-history (default-to (list) (map-get? payment-history loan-id))))
        
        (asserts! (is-eq caller (get borrower loan)) ERR-UNAUTHORIZED)
        (asserts! (is-eq (get status loan) "active") ERR-LOAN-NOT-ACTIVE)
        (asserts! (> payment-amount u0) ERR-INVALID-AMOUNT)
        
        ;; Calculate interest and principal portions
        (let ((remaining-balance (- (get amount-requested loan) (get amount-repaid loan)))
              (monthly-interest-rate (/ (get interest-rate loan) u1200))
              (interest-portion (/ (* remaining-balance monthly-interest-rate) u10000))
              (principal-portion (- payment-amount interest-portion))
              (new-balance (- remaining-balance principal-portion))
              (payment-id (+ (get payments-made loan) u1)))
            
            (asserts! (>= payment-amount (get monthly-payment loan)) ERR-PAYMENT-TOO-LOW)
            
            ;; Record payment
            (let ((payment-record {
                payment-id: payment-id,
                amount: payment-amount,
                interest-portion: interest-portion,
                principal-portion: principal-portion,
                late-fee: u0,
                payment-date: stacks-block-height,
                remaining-balance: new-balance
            }))
                (map-set payment-history loan-id 
                    (unwrap! (as-max-len? (append current-history payment-record) u100) ERR-INVALID-PARAMETERS))
            )
            
            ;; Update loan
            (let ((loan-completed (<= new-balance u0)))
                (map-set loans loan-id 
                    (merge loan {
                        amount-repaid: (+ (get amount-repaid loan) payment-amount),
                        payments-made: payment-id,
                        status: (if loan-completed "completed" "active")
                    }))
                
                ;; Update borrower profile
                (map-set borrower-profiles caller 
                    (merge borrower-profile {
                        total-repaid: (+ (get total-repaid borrower-profile) payment-amount),
                        credit-score: (if loan-completed 
                            (if (>= (+ (get credit-score borrower-profile) u10) u850) u850 (+ (get credit-score borrower-profile) u10))
                            (get credit-score borrower-profile))
                    }))
                
                (ok loan-completed)
            )
        )
    )
)

;; Calculate monthly payment (simplified)
(define-private (calculate-monthly-payment (principal uint) (annual-rate uint) (term-months uint))
    (let ((monthly-rate (/ annual-rate u1200))
          (base-payment (/ principal term-months))
          (interest-payment (/ (* principal monthly-rate) u10000)))
        (+ base-payment interest-payment)
    )
)

;; Update loan status (admin only)
(define-public (update-loan-status (loan-id uint) (new-status (string-ascii 20)))
    (let ((caller tx-sender)
          (loan (unwrap! (map-get? loans loan-id) ERR-NOT-FOUND)))
        
        (asserts! (is-eq caller (var-get contract-admin)) ERR-UNAUTHORIZED)
        (map-set loans loan-id (merge loan {status: new-status}))
        (ok true)
    )
)

;; Set platform fee rate (admin only)
(define-public (set-platform-fee-rate (new-rate uint))
    (let ((caller tx-sender))
        (asserts! (is-eq caller (var-get contract-admin)) ERR-UNAUTHORIZED)
        (asserts! (<= new-rate u1000) ERR-INVALID-PARAMETERS)
        (var-set platform-fee-rate new-rate)
        (ok true)
    )
)

;; Read-only functions

;; Get loan details
(define-read-only (get-loan-details (loan-id uint))
    (map-get? loans loan-id)
)

;; Get borrower profile
(define-read-only (get-borrower-profile (borrower principal))
    (map-get? borrower-profiles borrower)
)

;; Get lender profile
(define-read-only (get-lender-profile (lender principal))
    (map-get? lender-profiles lender)
)

;; Get loan funders
(define-read-only (get-loan-funders (loan-id uint))
    (map-get? loan-funders loan-id)
)

;; Get payment history
(define-read-only (get-payment-history (loan-id uint))
    (map-get? payment-history loan-id)
)

;; Get borrower's loans
(define-read-only (get-borrower-loans (borrower principal))
    (map-get? borrower-loans borrower)
)

;; Get lender's loans
(define-read-only (get-lender-loans (lender principal))
    (map-get? lender-loans lender)
)

;; Get platform statistics
(define-read-only (get-platform-stats)
    {
        total-loans-created: (var-get total-loans-created),
        total-amount-funded: (var-get total-amount-funded),
        next-loan-id: (var-get next-loan-id),
        platform-fee-rate: (var-get platform-fee-rate)
    }
)

;; Calculate loan metrics
(define-read-only (calculate-loan-metrics (loan-id uint))
    (match (map-get? loans loan-id)
        loan-data
        (let ((remaining-balance (- (get amount-requested loan-data) (get amount-repaid loan-data)))
              (progress-percentage (if (> (get amount-requested loan-data) u0)
                  (/ (* (get amount-repaid loan-data) u100) (get amount-requested loan-data))
                  u0)))
            (some {
                remaining-balance: remaining-balance,
                progress-percentage: progress-percentage,
                payments-remaining: (- (get term-months loan-data) (get payments-made loan-data)),
                total-interest-paid: (- (get amount-repaid loan-data) 
                    (if (<= (get amount-repaid loan-data) (get amount-requested loan-data)) (get amount-repaid loan-data) (get amount-requested loan-data)))
            })
        )
        none
    )
)
