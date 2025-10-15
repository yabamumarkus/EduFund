;; Reputation System Contract
;; Manages credit scores, borrower history, and lender ratings

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u200))
(define-constant ERR-NOT-FOUND (err u201))
(define-constant ERR-INVALID-RATING (err u202))
(define-constant ERR-ALREADY-RATED (err u203))
(define-constant ERR-INVALID-PARAMETERS (err u204))
(define-constant ERR-INSUFFICIENT-HISTORY (err u205))
(define-constant ERR-COLLATERAL-LOCKED (err u206))

;; Data Variables
(define-data-var contract-admin principal tx-sender)
(define-data-var min-credit-score uint u300)
(define-data-var max-credit-score uint u850)
(define-data-var base-credit-score uint u650)
(define-data-var total-ratings-given uint u0)

;; Credit Score Management
(define-map borrower-credit-scores principal {
    current-score: uint,
    previous-score: uint,
    last-updated: uint,
    payment-history-score: uint,
    loan-diversity-score: uint,
    credit-utilization-score: uint,
    account-age-score: uint,
    total-loans: uint,
    successful-loans: uint,
    default-count: uint,
    late-payments: uint,
    on-time-payments: uint
})

(define-map lender-reputation principal {
    rating: uint,
    total-ratings: uint,
    total-loans-funded: uint,
    successful-investments: uint,
    average-return: uint,
    risk-tolerance: uint,
    response-time: uint,
    helpfulness-score: uint,
    last-activity: uint,
    verified-lender: bool
})

(define-map borrower-payment-history principal (list 100 {
    loan-id: uint,
    payment-date: uint,
    amount: uint,
    status: (string-ascii 20),
    days-late: uint,
    penalty-paid: uint
}))

(define-map lender-ratings uint {
    rated-lender: principal,
    rating-borrower: principal,
    loan-id: uint,
    overall-rating: uint,
    communication-rating: uint,
    fairness-rating: uint,
    support-rating: uint,
    comments: (optional (string-ascii 500)),
    rating-date: uint
})

(define-map collateral-deposits principal {
    total-deposited: uint,
    available-balance: uint,
    locked-balance: uint,
    collateral-types: (list 10 {
        asset-type: (string-ascii 50),
        amount: uint,
        value-usd: uint,
        locked: bool,
        deposit-date: uint
    }),
    last-updated: uint
})

(define-map risk-assessments principal {
    risk-score: uint,
    income-verification: bool,
    employment-status: (string-ascii 50),
    debt-to-income-ratio: uint,
    educational-background: (string-ascii 100),
    co-signer-available: bool,
    assessment-date: uint,
    assessed-by: principal,
    validity-period: uint
})

(define-map borrower-references principal (list 5 {
    reference-type: (string-ascii 50),
    reference-name: (string-ascii 100),
    contact-info: (string-ascii 200),
    relationship: (string-ascii 50),
    verification-status: (string-ascii 20),
    added-date: uint
}))

(define-map credit-inquiries principal (list 50 {
    inquiry-date: uint,
    inquiry-type: (string-ascii 50),
    inquiring-party: principal,
    loan-amount: uint,
    result: (string-ascii 20)
}))

;; Public Functions

;; Initialize borrower credit profile
(define-public (initialize-credit-profile (borrower principal))
    (let ((caller tx-sender))
        (asserts! (is-eq caller (var-get contract-admin)) ERR-UNAUTHORIZED)
        (asserts! (is-none (map-get? borrower-credit-scores borrower)) ERR-INVALID-PARAMETERS)
        
        (map-set borrower-credit-scores borrower {
            current-score: (var-get base-credit-score),
            previous-score: (var-get base-credit-score),
            last-updated: stacks-block-height,
            payment-history-score: u35,
            loan-diversity-score: u10,
            credit-utilization-score: u30,
            account-age-score: u15,
            total-loans: u0,
            successful-loans: u0,
            default-count: u0,
            late-payments: u0,
            on-time-payments: u0
        })
        (ok true)
    )
)

;; Update borrower credit score based on payment
(define-public (update-credit-score-on-payment 
    (borrower principal)
    (loan-id uint)
    (payment-amount uint)
    (on-time bool)
    (days-late uint))
    (let ((caller tx-sender)
          (current-score (unwrap! (map-get? borrower-credit-scores borrower) ERR-NOT-FOUND))
          (current-history (default-to (list) (map-get? borrower-payment-history borrower))))
        
        (asserts! (is-eq caller (var-get contract-admin)) ERR-UNAUTHORIZED)
        
        ;; Add payment to history
        (let ((payment-record {
            loan-id: loan-id,
            payment-date: stacks-block-height,
            amount: payment-amount,
            status: (if on-time "on-time" "late"),
            days-late: days-late,
            penalty-paid: (if on-time u0 (* payment-amount u5 (/ u1 u100)))
        }))
            (map-set borrower-payment-history borrower 
                (unwrap! (as-max-len? (append current-history payment-record) u100) ERR-INVALID-PARAMETERS))
        )
        
        ;; Calculate score adjustment
        (let ((score-adjustment (if on-time u5 (- u0 (* days-late u2))))
              (new-on-time (if on-time (+ (get on-time-payments current-score) u1) (get on-time-payments current-score)))
              (new-late (if on-time (get late-payments current-score) (+ (get late-payments current-score) u1)))
              (total-payments (+ new-on-time new-late))
              (temp-score (+ (get current-score current-score) score-adjustment))
              (new-score (if (> temp-score (var-get max-credit-score)) 
                  (var-get max-credit-score) 
                  (if (< temp-score (var-get min-credit-score)) 
                      (var-get min-credit-score) 
                      temp-score))))
            
            (map-set borrower-credit-scores borrower 
                (merge current-score {
                    current-score: new-score,
                    previous-score: (get current-score current-score),
                    last-updated: stacks-block-height,
                    payment-history-score: (get payment-history-score current-score),
                    on-time-payments: new-on-time,
                    late-payments: new-late
                }))
            (ok new-score)
        )
    )
)

;; Rate a lender after loan completion
(define-public (rate-lender 
    (lender principal)
    (loan-id uint)
    (overall-rating uint)
    (communication-rating uint)
    (fairness-rating uint)
    (support-rating uint)
    (comments (optional (string-ascii 500))))
    (let ((caller tx-sender)
          (rating-id (var-get total-ratings-given))
          (lender-rep (default-to {
              rating: u50,
              total-ratings: u0,
              total-loans-funded: u0,
              successful-investments: u0,
              average-return: u0,
              risk-tolerance: u50,
              response-time: u24,
              helpfulness-score: u50,
              last-activity: stacks-block-height,
              verified-lender: false
          } (map-get? lender-reputation lender))))
        
        (asserts! (and (>= overall-rating u1) (<= overall-rating u100)) ERR-INVALID-RATING)
        (asserts! (and (>= communication-rating u1) (<= communication-rating u100)) ERR-INVALID-RATING)
        (asserts! (and (>= fairness-rating u1) (<= fairness-rating u100)) ERR-INVALID-RATING)
        (asserts! (and (>= support-rating u1) (<= support-rating u100)) ERR-INVALID-RATING)
        
        ;; Store rating
        (map-set lender-ratings rating-id {
            rated-lender: lender,
            rating-borrower: caller,
            loan-id: loan-id,
            overall-rating: overall-rating,
            communication-rating: communication-rating,
            fairness-rating: fairness-rating,
            support-rating: support-rating,
            comments: comments,
            rating-date: stacks-block-height
        })
        
        ;; Update lender reputation
        (let ((total-ratings (+ (get total-ratings lender-rep) u1))
              (weighted-rating (+ (* (get rating lender-rep) (get total-ratings lender-rep)) overall-rating))
              (new-avg-rating (/ weighted-rating total-ratings)))
            
            (map-set lender-reputation lender 
                (merge lender-rep {
                    rating: new-avg-rating,
                    total-ratings: total-ratings,
                    helpfulness-score: (/ (+ communication-rating fairness-rating support-rating) u3),
                    last-activity: stacks-block-height
                }))
        )
        
        (var-set total-ratings-given (+ rating-id u1))
        (ok true)
    )
)

;; Deposit collateral
(define-public (deposit-collateral 
    (asset-type (string-ascii 50))
    (amount uint)
    (value-usd uint))
    (let ((caller tx-sender)
          (current-collateral (default-to {
              total-deposited: u0,
              available-balance: u0,
              locked-balance: u0,
              collateral-types: (list),
              last-updated: u0
          } (map-get? collateral-deposits caller))))
        
        (asserts! (> amount u0) ERR-INVALID-PARAMETERS)
        (asserts! (> value-usd u0) ERR-INVALID-PARAMETERS)
        
        (let ((new-collateral-item {
            asset-type: asset-type,
            amount: amount,
            value-usd: value-usd,
            locked: false,
            deposit-date: stacks-block-height
        }))
            (map-set collateral-deposits caller 
                (merge current-collateral {
                    total-deposited: (+ (get total-deposited current-collateral) value-usd),
                    available-balance: (+ (get available-balance current-collateral) value-usd),
                    collateral-types: (unwrap! (as-max-len? 
                        (append (get collateral-types current-collateral) new-collateral-item) u10) 
                        ERR-INVALID-PARAMETERS),
                    last-updated: stacks-block-height
                }))
            (ok true)
        )
    )
)

;; Lock collateral for loan
(define-public (lock-collateral (borrower principal) (collateral-value uint))
    (let ((caller tx-sender)
          (collateral-info (unwrap! (map-get? collateral-deposits borrower) ERR-NOT-FOUND)))
        
        (asserts! (is-eq caller (var-get contract-admin)) ERR-UNAUTHORIZED)
        (asserts! (>= (get available-balance collateral-info) collateral-value) ERR-INVALID-PARAMETERS)
        
        (map-set collateral-deposits borrower 
            (merge collateral-info {
                available-balance: (- (get available-balance collateral-info) collateral-value),
                locked-balance: (+ (get locked-balance collateral-info) collateral-value),
                last-updated: stacks-block-height
            }))
        (ok true)
    )
)

;; Release collateral after loan completion
(define-public (release-collateral (borrower principal) (collateral-value uint))
    (let ((caller tx-sender)
          (collateral-info (unwrap! (map-get? collateral-deposits borrower) ERR-NOT-FOUND)))
        
        (asserts! (is-eq caller (var-get contract-admin)) ERR-UNAUTHORIZED)
        (asserts! (>= (get locked-balance collateral-info) collateral-value) ERR-INVALID-PARAMETERS)
        
        (map-set collateral-deposits borrower 
            (merge collateral-info {
                available-balance: (+ (get available-balance collateral-info) collateral-value),
                locked-balance: (- (get locked-balance collateral-info) collateral-value),
                last-updated: stacks-block-height
            }))
        (ok true)
    )
)

;; Perform risk assessment
(define-public (perform-risk-assessment 
    (borrower principal)
    (income-verified bool)
    (employment-status (string-ascii 50))
    (debt-to-income-ratio uint)
    (educational-background (string-ascii 100))
    (co-signer-available bool))
    (let ((caller tx-sender))
        
        (asserts! (is-eq caller (var-get contract-admin)) ERR-UNAUTHORIZED)
        (asserts! (<= debt-to-income-ratio u100) ERR-INVALID-PARAMETERS)
        
        ;; Calculate risk score based on factors
        (let ((income-score (if income-verified u25 u10))
              (employment-score (if (is-eq employment-status "full-time") u20 
                  (if (is-eq employment-status "part-time") u15 u5)))
              (debt-score (- u25 (/ debt-to-income-ratio u4)))
              (education-score u15)
              (cosigner-score (if co-signer-available u15 u0))
              (total-risk-score (+ income-score employment-score debt-score education-score cosigner-score)))
            
            (map-set risk-assessments borrower {
                risk-score: total-risk-score,
                income-verification: income-verified,
                employment-status: employment-status,
                debt-to-income-ratio: debt-to-income-ratio,
                educational-background: educational-background,
                co-signer-available: co-signer-available,
                assessment-date: stacks-block-height,
                assessed-by: caller,
                validity-period: (+ stacks-block-height u26280)
            })
            (ok total-risk-score)
        )
    )
)

;; Read-only Functions

;; Get borrower credit score
(define-read-only (get-borrower-credit-score (borrower principal))
    (map-get? borrower-credit-scores borrower)
)

;; Get lender reputation
(define-read-only (get-lender-reputation (lender principal))
    (map-get? lender-reputation lender)
)

;; Get payment history
(define-read-only (get-payment-history (borrower principal))
    (map-get? borrower-payment-history borrower)
)

;; Get collateral information
(define-read-only (get-collateral-info (borrower principal))
    (map-get? collateral-deposits borrower)
)

;; Get risk assessment
(define-read-only (get-risk-assessment (borrower principal))
    (map-get? risk-assessments borrower)
)

;; Get reputation system statistics
(define-read-only (get-system-stats)
    {
        total-ratings-given: (var-get total-ratings-given),
        min-credit-score: (var-get min-credit-score),
        max-credit-score: (var-get max-credit-score),
        base-credit-score: (var-get base-credit-score)
    }
)
