;; lease-administration-system
;; Comprehensive lease administration contract for commercial lease management
;; Handles lease creation, modification, rent processing, and compliance tracking

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_LEASE_NOT_FOUND (err u101))
(define-constant ERR_INVALID_AMOUNT (err u102))
(define-constant ERR_LEASE_EXPIRED (err u103))
(define-constant ERR_INSUFFICIENT_PAYMENT (err u104))
(define-constant ERR_ALREADY_EXISTS (err u105))
(define-constant ERR_INVALID_DATE (err u106))
(define-constant ERR_LEASE_INACTIVE (err u107))

;; lease status constants
(define-constant LEASE_ACTIVE u1)
(define-constant LEASE_EXPIRED u2)
(define-constant LEASE_TERMINATED u3)
(define-constant LEASE_PENDING u4)

;; compliance status constants
(define-constant COMPLIANT u1)
(define-constant NON_COMPLIANT u2)
(define-constant PENDING_REVIEW u3)

;; data maps and vars
(define-map leases
  { lease-id: uint }
  {
    tenant: principal,
    property-id: uint,
    start-date: uint,
    end-date: uint,
    monthly-rent: uint,
    security-deposit: uint,
    lease-terms: (string-ascii 500),
    status: uint,
    created-at: uint,
    last-updated: uint
  }
)

(define-map lease-payments
  { lease-id: uint, payment-period: uint }
  {
    amount-due: uint,
    amount-paid: uint,
    due-date: uint,
    paid-date: (optional uint),
    payment-status: uint,
    late-fees: uint
  }
)

(define-map tenant-profiles
  { tenant: principal }
  {
    name: (string-ascii 100),
    contact-info: (string-ascii 200),
    credit-score: uint,
    lease-history: (list 10 uint),
    compliance-score: uint,
    created-at: uint
  }
)

(define-map property-records
  { property-id: uint }
  {
    address: (string-ascii 200),
    property-type: (string-ascii 50),
    square-footage: uint,
    amenities: (string-ascii 300),
    owner: principal,
    valuation: uint,
    status: uint
  }
)

(define-map compliance-records
  { lease-id: uint }
  {
    last-inspection: uint,
    compliance-status: uint,
    violations: (list 5 (string-ascii 100)),
    next-review: uint,
    inspector: (optional principal)
  }
)

(define-map lease-modifications
  { lease-id: uint, modification-id: uint }
  {
    modification-type: (string-ascii 50),
    old-terms: (string-ascii 500),
    new-terms: (string-ascii 500),
    effective-date: uint,
    approved-by: principal,
    created-at: uint
  }
)

;; counters
(define-data-var next-lease-id uint u1)
(define-data-var next-property-id uint u1)
(define-data-var next-modification-id uint u1)

;; payment status constants
(define-constant PAYMENT_PENDING u1)
(define-constant PAYMENT_PAID u2)
(define-constant PAYMENT_LATE u3)
(define-constant PAYMENT_PARTIAL u4)

;; private functions
(define-private (is-authorized (caller principal))
  (or (is-eq caller CONTRACT_OWNER) (is-eq caller tx-sender))
)

(define-private (calculate-late-fee (rent-amount uint) (days-late uint))
  (if (> days-late u0)
    (/ (* rent-amount days-late) u100) ;; 1% per day late
    u0
  )
)

(define-private (is-lease-active (lease-id uint))
  (match (map-get? leases { lease-id: lease-id })
    lease-data (is-eq (get status lease-data) LEASE_ACTIVE)
    false
  )
)

(define-private (update-compliance-score (tenant principal) (score-change int))
  (match (map-get? tenant-profiles { tenant: tenant })
    profile (
      let (
        (current-score (get compliance-score profile))
        (new-score (if (> score-change 0)
          (+ current-score (to-uint score-change))
          (if (> current-score (to-uint (- 0 score-change)))
            (- current-score (to-uint (- 0 score-change)))
            u0
          )
        ))
      )
      (map-set tenant-profiles
        { tenant: tenant }
        (merge profile { compliance-score: new-score })
      )
      true
    )
    false
  )
)

;; public functions

;; Create a new lease agreement
(define-public (create-lease
  (tenant principal)
  (property-id uint)
  (start-date uint)
  (end-date uint)
  (monthly-rent uint)
  (security-deposit uint)
  (lease-terms (string-ascii 500))
)
  (let (
    (lease-id (var-get next-lease-id))
    (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
  )
    (asserts! (is-authorized tx-sender) ERR_UNAUTHORIZED)
    (asserts! (> end-date start-date) ERR_INVALID_DATE)
    (asserts! (> monthly-rent u0) ERR_INVALID_AMOUNT)
    (asserts! (is-none (map-get? leases { lease-id: lease-id })) ERR_ALREADY_EXISTS)
    
    ;; Create the lease record
    (map-set leases
      { lease-id: lease-id }
      {
        tenant: tenant,
        property-id: property-id,
        start-date: start-date,
        end-date: end-date,
        monthly-rent: monthly-rent,
        security-deposit: security-deposit,
        lease-terms: lease-terms,
        status: LEASE_ACTIVE,
        created-at: current-time,
        last-updated: current-time
      }
    )
    
    ;; Update tenant profile if exists, otherwise create new one
    (match (map-get? tenant-profiles { tenant: tenant })
      existing-profile (
        map-set tenant-profiles
          { tenant: tenant }
          (merge existing-profile {
            lease-history: (unwrap-panic (as-max-len? 
              (append (get lease-history existing-profile) lease-id) u10))
          })
      )
      (map-set tenant-profiles
        { tenant: tenant }
        {
          name: "",
          contact-info: "",
          credit-score: u0,
          lease-history: (list lease-id),
          compliance-score: u100,
          created-at: current-time
        }
      )
    )
    
    ;; Initialize compliance record
    (map-set compliance-records
      { lease-id: lease-id }
      {
        last-inspection: u0,
        compliance-status: COMPLIANT,
        violations: (list),
        next-review: (+ current-time u2628000), ;; 30 days from now
        inspector: none
      }
    )
    
    ;; Increment lease counter
    (var-set next-lease-id (+ lease-id u1))
    
    (ok lease-id)
  )
)

;; Process rent payment for a specific period
(define-public (process-payment (lease-id uint) (payment-period uint) (amount uint))
  (let (
    (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    (lease-data (unwrap! (map-get? leases { lease-id: lease-id }) ERR_LEASE_NOT_FOUND))
    (payment-key { lease-id: lease-id, payment-period: payment-period })
  )
    (asserts! (is-lease-active lease-id) ERR_LEASE_INACTIVE)
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    
    (match (map-get? lease-payments payment-key)
      existing-payment (
        let (
          (total-paid (+ (get amount-paid existing-payment) amount))
          (amount-due (get amount-due existing-payment))
          (days-late (if (> current-time (get due-date existing-payment))
            (/ (- current-time (get due-date existing-payment)) u86400)
            u0))
          (late-fees (calculate-late-fee (get monthly-rent lease-data) days-late))
          (total-due (+ amount-due late-fees))
          (payment-status (if (>= total-paid total-due)
            PAYMENT_PAID
            (if (> total-paid u0) PAYMENT_PARTIAL PAYMENT_PENDING)))
        )
        (map-set lease-payments
          payment-key
          (merge existing-payment {
            amount-paid: total-paid,
            paid-date: (some current-time),
            payment-status: payment-status,
            late-fees: late-fees
          })
        )
        
        ;; Update compliance score based on payment behavior
        (if (is-eq payment-status PAYMENT_PAID)
          (update-compliance-score (get tenant lease-data) 5)
          (if (is-eq payment-status PAYMENT_LATE)
            (update-compliance-score (get tenant lease-data) -10)
            true
          )
        )
        
        (ok payment-status)
      )
      ;; Create new payment record if it doesn't exist
      (
        let (
          (due-date (+ (get start-date lease-data) (* payment-period u2628000))) ;; 30 days per period
          (amount-due (get monthly-rent lease-data))
          (days-late (if (> current-time due-date) (/ (- current-time due-date) u86400) u0))
          (late-fees (calculate-late-fee amount-due days-late))
          (total-due (+ amount-due late-fees))
          (payment-status (if (>= amount total-due) PAYMENT_PAID PAYMENT_PARTIAL))
        )
        (map-set lease-payments
          payment-key
          {
            amount-due: amount-due,
            amount-paid: amount,
            due-date: due-date,
            paid-date: (some current-time),
            payment-status: payment-status,
            late-fees: late-fees
          }
        )
        
        ;; Update compliance score
        (if (is-eq payment-status PAYMENT_PAID)
          (update-compliance-score (get tenant lease-data) 5)
          (update-compliance-score (get tenant lease-data) -5)
        )
        
        (ok payment-status)
      )
    )
  )
)

;; Update lease terms and create modification record
(define-public (modify-lease
  (lease-id uint)
  (modification-type (string-ascii 50))
  (new-terms (string-ascii 500))
  (effective-date uint)
)
  (let (
    (lease-data (unwrap! (map-get? leases { lease-id: lease-id }) ERR_LEASE_NOT_FOUND))
    (modification-id (var-get next-modification-id))
    (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
  )
    (asserts! (is-authorized tx-sender) ERR_UNAUTHORIZED)
    (asserts! (is-lease-active lease-id) ERR_LEASE_INACTIVE)
    (asserts! (>= effective-date current-time) ERR_INVALID_DATE)
    
    ;; Create modification record
    (map-set lease-modifications
      { lease-id: lease-id, modification-id: modification-id }
      {
        modification-type: modification-type,
        old-terms: (get lease-terms lease-data),
        new-terms: new-terms,
        effective-date: effective-date,
        approved-by: tx-sender,
        created-at: current-time
      }
    )
    
    ;; Update lease with new terms
    (map-set leases
      { lease-id: lease-id }
      (merge lease-data {
        lease-terms: new-terms,
        last-updated: current-time
      })
    )
    
    ;; Increment modification counter
    (var-set next-modification-id (+ modification-id u1))
    
    (ok modification-id)
  )
)

;; Track compliance status for a lease
(define-public (track-compliance
  (lease-id uint)
  (compliance-status uint)
  (violations (list 5 (string-ascii 100)))
  (inspector principal)
)
  (let (
    (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    (lease-data (unwrap! (map-get? leases { lease-id: lease-id }) ERR_LEASE_NOT_FOUND))
  )
    (asserts! (is-authorized tx-sender) ERR_UNAUTHORIZED)
    (asserts! (is-lease-active lease-id) ERR_LEASE_INACTIVE)
    
    ;; Update compliance record
    (map-set compliance-records
      { lease-id: lease-id }
      {
        last-inspection: current-time,
        compliance-status: compliance-status,
        violations: violations,
        next-review: (+ current-time u2628000), ;; Next review in 30 days
        inspector: (some inspector)
      }
    )
    
    ;; Update tenant compliance score based on status
    (let (
      (score-change (if (is-eq compliance-status COMPLIANT)
        10
        (if (is-eq compliance-status NON_COMPLIANT) -20 0)
      ))
    )
      (update-compliance-score (get tenant lease-data) score-change)
    )
    
    (ok true)
  )
)

;; Handle lease renewal process
(define-public (manage-renewal
  (lease-id uint)
  (new-end-date uint)
  (new-monthly-rent uint)
  (renewal-terms (string-ascii 500))
)
  (let (
    (lease-data (unwrap! (map-get? leases { lease-id: lease-id }) ERR_LEASE_NOT_FOUND))
    (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    (modification-id (var-get next-modification-id))
  )
    (asserts! (is-authorized tx-sender) ERR_UNAUTHORIZED)
    (asserts! (is-lease-active lease-id) ERR_LEASE_INACTIVE)
    (asserts! (> new-end-date (get end-date lease-data)) ERR_INVALID_DATE)
    (asserts! (> new-monthly-rent u0) ERR_INVALID_AMOUNT)
    
    ;; Create renewal modification record
    (map-set lease-modifications
      { lease-id: lease-id, modification-id: modification-id }
      {
        modification-type: "RENEWAL",
        old-terms: (get lease-terms lease-data),
        new-terms: renewal-terms,
        effective-date: (get end-date lease-data),
        approved-by: tx-sender,
        created-at: current-time
      }
    )
    
    ;; Update lease with renewal terms
    (map-set leases
      { lease-id: lease-id }
      (merge lease-data {
        end-date: new-end-date,
        monthly-rent: new-monthly-rent,
        lease-terms: renewal-terms,
        last-updated: current-time
      })
    )
    
    ;; Increment modification counter
    (var-set next-modification-id (+ modification-id u1))
    
    ;; Update tenant compliance score for successful renewal
    (update-compliance-score (get tenant lease-data) 15)
    
    (ok modification-id)
  )
)

;; Terminate lease
(define-public (terminate-lease (lease-id uint) (termination-reason (string-ascii 200)))
  (let (
    (lease-data (unwrap! (map-get? leases { lease-id: lease-id }) ERR_LEASE_NOT_FOUND))
    (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
  )
    (asserts! (is-authorized tx-sender) ERR_UNAUTHORIZED)
    (asserts! (is-lease-active lease-id) ERR_LEASE_INACTIVE)
    
    ;; Update lease status to terminated
    (map-set leases
      { lease-id: lease-id }
      (merge lease-data {
        status: LEASE_TERMINATED,
        last-updated: current-time
      })
    )
    
    (ok true)
  )
)

;; Read-only functions for data retrieval
(define-read-only (get-lease-details (lease-id uint))
  (map-get? leases { lease-id: lease-id })
)

(define-read-only (get-payment-status (lease-id uint) (payment-period uint))
  (map-get? lease-payments { lease-id: lease-id, payment-period: payment-period })
)

(define-read-only (get-tenant-profile (tenant principal))
  (map-get? tenant-profiles { tenant: tenant })
)

(define-read-only (get-compliance-record (lease-id uint))
  (map-get? compliance-records { lease-id: lease-id })
)

(define-read-only (get-modification-history (lease-id uint) (modification-id uint))
  (map-get? lease-modifications { lease-id: lease-id, modification-id: modification-id })
)
