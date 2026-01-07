;; HopeFi - Humanitarian Micro-Credit Smart Contract
;; Emergency loan platform for crisis-affected individuals

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-INVALID-AMOUNT (err u101))
(define-constant ERR-INSUFFICIENT-FUNDS (err u102))
(define-constant ERR-LOAN-NOT-FOUND (err u103))
(define-constant ERR-ALREADY-EXISTS (err u104))
(define-constant ERR-INVALID-STATUS (err u105))
(define-constant ERR-POOL-NOT-FOUND (err u106))
(define-constant ERR-NOT-ELIGIBLE (err u107))
(define-constant ERR-PAYMENT-FAILED (err u108))
(define-constant ERR-ALREADY-ACTIVE-LOAN (err u109))
(define-constant ERR-INVALID-PARAMETERS (err u110))

;; Loan status codes
(define-constant STATUS-PENDING u1)
(define-constant STATUS-APPROVED u2)
(define-constant STATUS-ACTIVE u3)
(define-constant STATUS-REPAID u4)
(define-constant STATUS-DEFAULTED u5)
(define-constant STATUS-GRACE-PERIOD u6)

;; Maximum values
(define-constant MAX-LOAN-AMOUNT u100000000) ;; 100 STX in microstacks
(define-constant MIN-LOAN-AMOUNT u1000000) ;; 1 STX
(define-constant MAX-REPAYMENT-MONTHS u24)
(define-constant MIN-CREDIT-SCORE u0)
(define-constant MAX-CREDIT-SCORE u1000)
(define-constant INITIAL-CREDIT-SCORE u500)

;; Data Variables
(define-data-var loan-id-nonce uint u0)
(define-data-var pool-id-nonce uint u0)
(define-data-var total-loans-disbursed uint u0)
(define-data-var total-amount-repaid uint u0)
(define-data-var platform-admin principal CONTRACT-OWNER)

;; Data Maps

;; Loan Pool Storage
(define-map loan-pools
  { pool-id: uint }
  {
    pool-name: (string-ascii 50),
    total-funds: uint,
    available-funds: uint,
    loans-funded: uint,
    created-by: principal,
    created-at: uint,
    active: bool
  }
)

;; Loan Application Storage
(define-map loans
  { loan-id: uint }
  {
    borrower: principal,
    pool-id: uint,
    amount: uint,
    repayment-months: uint,
    monthly-payment: uint,
    amount-repaid: uint,
    crisis-type: (string-ascii 100),
    crisis-verified: bool,
    status: uint,
    applied-at: uint,
    approved-at: uint,
    grace-period-end: uint,
    payments-made: uint,
    last-payment-at: uint
  }
)

;; Borrower Profile Storage
(define-map borrower-profiles
  { borrower: principal }
  {
    total-loans: uint,
    active-loans: uint,
    completed-loans: uint,
    defaulted-loans: uint,
    total-borrowed: uint,
    total-repaid: uint,
    credit-score: uint,
    registration-date: uint,
    last-loan-date: uint
  }
)

;; Donor Contributions Storage
(define-map donor-contributions
  { donor: principal, pool-id: uint }
  {
    total-contributed: uint,
    contribution-count: uint,
    first-contribution: uint,
    last-contribution: uint
  }
)

;; Active loan tracking per borrower
(define-map borrower-active-loan
  { borrower: principal }
  { loan-id: uint }
)

;; Administrative Functions

(define-public (set-platform-admin (new-admin principal))
  (begin
    (asserts! (is-eq tx-sender (var-get platform-admin)) ERR-NOT-AUTHORIZED)
    (ok (var-set platform-admin new-admin))
  )
)

;; Pool Management Functions

(define-public (create-loan-pool (pool-name (string-ascii 50)))
  (let
    (
      (new-pool-id (+ (var-get pool-id-nonce) u1))
    )
    (asserts! (> (len pool-name) u0) ERR-INVALID-PARAMETERS)
    (map-set loan-pools
      { pool-id: new-pool-id }
      {
        pool-name: pool-name,
        total-funds: u0,
        available-funds: u0,
        loans-funded: u0,
        created-by: tx-sender,
        created-at: stacks-block-height,
        active: true
      }
    )
    (var-set pool-id-nonce new-pool-id)
    (ok new-pool-id)
  )
)

(define-public (fund-pool (pool-id uint) (amount uint))
  (let
    (
      (pool (unwrap! (map-get? loan-pools { pool-id: pool-id }) ERR-POOL-NOT-FOUND))
      (donor-key { donor: tx-sender, pool-id: pool-id })
      (existing-contribution (default-to 
        { total-contributed: u0, contribution-count: u0, first-contribution: u0, last-contribution: u0 }
        (map-get? donor-contributions donor-key)
      ))
    )
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (get active pool) ERR-INVALID-STATUS)
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (map-set loan-pools
      { pool-id: pool-id }
      (merge pool {
        total-funds: (+ (get total-funds pool) amount),
        available-funds: (+ (get available-funds pool) amount)
      })
    )
    (map-set donor-contributions
      donor-key
      {
        total-contributed: (+ (get total-contributed existing-contribution) amount),
        contribution-count: (+ (get contribution-count existing-contribution) u1),
        first-contribution: (if (is-eq (get contribution-count existing-contribution) u0)
          stacks-block-height
          (get first-contribution existing-contribution)
        ),
        last-contribution: stacks-block-height
      }
    )
    (ok true)
  )
)

;; Loan Application Functions

(define-public (apply-for-loan 
  (pool-id uint) 
  (amount uint) 
  (repayment-months uint) 
  (crisis-type (string-ascii 100))
)
  (let
    (
      (new-loan-id (+ (var-get loan-id-nonce) u1))
      (pool (unwrap! (map-get? loan-pools { pool-id: pool-id }) ERR-POOL-NOT-FOUND))
      (monthly-payment (/ amount repayment-months))
      (borrower-profile (get-or-create-borrower-profile tx-sender))
      (active-loan-check (map-get? borrower-active-loan { borrower: tx-sender }))
    )
    (asserts! (is-none active-loan-check) ERR-ALREADY-ACTIVE-LOAN)
    (asserts! (and (>= amount MIN-LOAN-AMOUNT) (<= amount MAX-LOAN-AMOUNT)) ERR-INVALID-AMOUNT)
    (asserts! (and (> repayment-months u0) (<= repayment-months MAX-REPAYMENT-MONTHS)) ERR-INVALID-PARAMETERS)
    (asserts! (<= amount (get available-funds pool)) ERR-INSUFFICIENT-FUNDS)
    (asserts! (> (len crisis-type) u0) ERR-INVALID-PARAMETERS)
    (asserts! (get active pool) ERR-INVALID-STATUS)
    (map-set loans
      { loan-id: new-loan-id }
      {
        borrower: tx-sender,
        pool-id: pool-id,
        amount: amount,
        repayment-months: repayment-months,
        monthly-payment: monthly-payment,
        amount-repaid: u0,
        crisis-type: crisis-type,
        crisis-verified: false,
        status: STATUS-PENDING,
        applied-at: stacks-block-height,
        approved-at: u0,
        grace-period-end: u0,
        payments-made: u0,
        last-payment-at: u0
      }
    )
    (var-set loan-id-nonce new-loan-id)
    (ok new-loan-id)
  )
)

(define-public (approve-loan-application (loan-id uint) (grace-period-blocks uint))
  (let
    (
      (loan (unwrap! (map-get? loans { loan-id: loan-id }) ERR-LOAN-NOT-FOUND))
      (pool (unwrap! (map-get? loan-pools { pool-id: (get pool-id loan) }) ERR-POOL-NOT-FOUND))
      (borrower (get borrower loan))
    )
    (asserts! (is-eq tx-sender (var-get platform-admin)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status loan) STATUS-PENDING) ERR-INVALID-STATUS)
    (asserts! (<= (get amount loan) (get available-funds pool)) ERR-INSUFFICIENT-FUNDS)
    (try! (as-contract (stx-transfer? (get amount loan) tx-sender borrower)))
    (map-set loans
      { loan-id: loan-id }
      (merge loan {
        status: STATUS-ACTIVE,
        approved-at: stacks-block-height,
        grace-period-end: (+ stacks-block-height grace-period-blocks),
        crisis-verified: true
      })
    )
    (map-set loan-pools
      { pool-id: (get pool-id loan) }
      (merge pool {
        available-funds: (- (get available-funds pool) (get amount loan)),
        loans-funded: (+ (get loans-funded pool) u1)
      })
    )
    (map-set borrower-active-loan
      { borrower: borrower }
      { loan-id: loan-id }
    )
    (update-borrower-profile-on-approval borrower (get amount loan))
    (var-set total-loans-disbursed (+ (var-get total-loans-disbursed) u1))
    (ok true)
  )
)

;; Repayment Functions

(define-public (make-payment (loan-id uint) (payment-amount uint))
  (let
    (
      (loan (unwrap! (map-get? loans { loan-id: loan-id }) ERR-LOAN-NOT-FOUND))
      (pool (unwrap! (map-get? loan-pools { pool-id: (get pool-id loan) }) ERR-POOL-NOT-FOUND))
      (remaining-balance (- (get amount loan) (get amount-repaid loan)))
    )
    (asserts! (is-eq tx-sender (get borrower loan)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status loan) STATUS-ACTIVE) ERR-INVALID-STATUS)
    (asserts! (> payment-amount u0) ERR-INVALID-AMOUNT)
    (asserts! (<= payment-amount remaining-balance) ERR-INVALID-AMOUNT)
    (try! (stx-transfer? payment-amount tx-sender (as-contract tx-sender)))
    (let
      (
        (new-amount-repaid (+ (get amount-repaid loan) payment-amount))
        (is-fully-repaid (is-eq new-amount-repaid (get amount loan)))
      )
      (map-set loans
        { loan-id: loan-id }
        (merge loan {
          amount-repaid: new-amount-repaid,
          payments-made: (+ (get payments-made loan) u1),
          last-payment-at: stacks-block-height,
          status: (if is-fully-repaid STATUS-REPAID STATUS-ACTIVE)
        })
      )
      (map-set loan-pools
        { pool-id: (get pool-id loan) }
        (merge pool {
          available-funds: (+ (get available-funds pool) payment-amount)
        })
      )
      (if is-fully-repaid
        (begin
          (map-delete borrower-active-loan { borrower: (get borrower loan) })
          (update-borrower-profile-on-completion (get borrower loan) payment-amount)
        )
        (update-borrower-repayment (get borrower loan) payment-amount)
      )
      (var-set total-amount-repaid (+ (var-get total-amount-repaid) payment-amount))
      (ok is-fully-repaid)
    )
  )
)

(define-public (request-grace-extension (loan-id uint) (additional-blocks uint))
  (let
    (
      (loan (unwrap! (map-get? loans { loan-id: loan-id }) ERR-LOAN-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get borrower loan)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status loan) STATUS-ACTIVE) ERR-INVALID-STATUS)
    (asserts! (and (> additional-blocks u0) (<= additional-blocks u4320)) ERR-INVALID-PARAMETERS)
    (map-set loans
      { loan-id: loan-id }
      (merge loan {
        grace-period-end: (+ (get grace-period-end loan) additional-blocks)
      })
    )
    (ok true)
  )
)

(define-public (mark-loan-defaulted (loan-id uint))
  (let
    (
      (loan (unwrap! (map-get? loans { loan-id: loan-id }) ERR-LOAN-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (var-get platform-admin)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status loan) STATUS-ACTIVE) ERR-INVALID-STATUS)
    (map-set loans
      { loan-id: loan-id }
      (merge loan { status: STATUS-DEFAULTED })
    )
    (map-delete borrower-active-loan { borrower: (get borrower loan) })
    (update-borrower-profile-on-default (get borrower loan))
    (ok true)
  )
)

;; Read-Only Functions

(define-read-only (get-loan-details (loan-id uint))
  (ok (unwrap! (map-get? loans { loan-id: loan-id }) ERR-LOAN-NOT-FOUND))
)

(define-read-only (get-pool-details (pool-id uint))
  (ok (unwrap! (map-get? loan-pools { pool-id: pool-id }) ERR-POOL-NOT-FOUND))
)

(define-read-only (get-borrower-profile (borrower principal))
  (ok (unwrap! (map-get? borrower-profiles { borrower: borrower }) ERR-NOT-FOUND))
)

(define-read-only (get-donor-contributions (donor principal) (pool-id uint))
  (ok (map-get? donor-contributions { donor: donor, pool-id: pool-id }))
)

(define-read-only (get-platform-statistics)
  (ok {
    total-loans-disbursed: (var-get total-loans-disbursed),
    total-amount-repaid: (var-get total-amount-repaid),
    current-loan-id: (var-get loan-id-nonce),
    current-pool-id: (var-get pool-id-nonce)
  })
)

(define-read-only (check-borrower-eligibility (borrower principal) (requested-amount uint))
  (let
    (
      (profile (default-to 
        {
          total-loans: u0,
          active-loans: u0,
          completed-loans: u0,
          defaulted-loans: u0,
          total-borrowed: u0,
          total-repaid: u0,
          credit-score: INITIAL-CREDIT-SCORE,
          registration-date: u0,
          last-loan-date: u0
        }
        (map-get? borrower-profiles { borrower: borrower })
      ))
      (has-active-loan (is-some (map-get? borrower-active-loan { borrower: borrower })))
      (credit-limit (calculate-credit-limit (get credit-score profile)))
    )
    (ok {
      eligible: (and 
        (not has-active-loan)
        (is-eq (get active-loans profile) u0)
        (<= requested-amount credit-limit)
        (>= (get credit-score profile) u300)
      ),
      credit-score: (get credit-score profile),
      credit-limit: credit-limit,
      has-active-loan: has-active-loan
    })
  )
)

;; Private Helper Functions

(define-private (get-or-create-borrower-profile (borrower principal))
  (default-to
    {
      total-loans: u0,
      active-loans: u0,
      completed-loans: u0,
      defaulted-loans: u0,
      total-borrowed: u0,
      total-repaid: u0,
      credit-score: INITIAL-CREDIT-SCORE,
      registration-date: stacks-block-height,
      last-loan-date: u0
    }
    (map-get? borrower-profiles { borrower: borrower })
  )
)

(define-private (update-borrower-profile-on-approval (borrower principal) (amount uint))
  (let
    (
      (profile (get-or-create-borrower-profile borrower))
    )
    (map-set borrower-profiles
      { borrower: borrower }
      (merge profile {
        total-loans: (+ (get total-loans profile) u1),
        active-loans: (+ (get active-loans profile) u1),
        total-borrowed: (+ (get total-borrowed profile) amount),
        last-loan-date: stacks-block-height
      })
    )
  )
)

(define-private (update-borrower-repayment (borrower principal) (payment uint))
  (let
    (
      (profile (get-or-create-borrower-profile borrower))
    )
    (map-set borrower-profiles
      { borrower: borrower }
      (merge profile {
        total-repaid: (+ (get total-repaid profile) payment)
      })
    )
  )
)

(define-private (update-borrower-profile-on-completion (borrower principal) (final-payment uint))
  (let
    (
      (profile (get-or-create-borrower-profile borrower))
      (calculated-score (+ (get credit-score profile) u50))
      (new-credit-score (if (<= calculated-score MAX-CREDIT-SCORE) calculated-score MAX-CREDIT-SCORE))
    )
    (map-set borrower-profiles
      { borrower: borrower }
      (merge profile {
        active-loans: (- (get active-loans profile) u1),
        completed-loans: (+ (get completed-loans profile) u1),
        total-repaid: (+ (get total-repaid profile) final-payment),
        credit-score: new-credit-score
      })
    )
  )
)

(define-private (update-borrower-profile-on-default (borrower principal))
  (let
    (
      (profile (get-or-create-borrower-profile borrower))
      (current-score (get credit-score profile))
      (new-credit-score (if (>= current-score u200) (- current-score u200) MIN-CREDIT-SCORE))
    )
    (map-set borrower-profiles
      { borrower: borrower }
      (merge profile {
        active-loans: (- (get active-loans profile) u1),
        defaulted-loans: (+ (get defaulted-loans profile) u1),
        credit-score: new-credit-score
      })
    )
  )
)

(define-private (calculate-credit-limit (credit-score uint))
  (if (>= credit-score u800)
    u100000000
    (if (>= credit-score u600)
      u50000000
      (if (>= credit-score u400)
        u20000000
        u10000000
      )
    )
  )
)

(define-constant ERR-NOT-FOUND (err u111))

;; title: humanitarian-loans
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

