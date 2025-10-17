;; property-operations-coordinator
;; Comprehensive property operations contract for commercial lease management
;; Handles maintenance requests, service coordination, building operations, and tenant satisfaction

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u200))
(define-constant ERR_REQUEST_NOT_FOUND (err u201))
(define-constant ERR_INVALID_STATUS (err u202))
(define-constant ERR_PROVIDER_NOT_FOUND (err u203))
(define-constant ERR_INVALID_RATING (err u204))
(define-constant ERR_ALREADY_ASSIGNED (err u205))
(define-constant ERR_INVALID_AMOUNT (err u206))
(define-constant ERR_REQUEST_CLOSED (err u207))

;; maintenance request status constants
(define-constant REQUEST_SUBMITTED u1)
(define-constant REQUEST_ASSIGNED u2)
(define-constant REQUEST_IN_PROGRESS u3)
(define-constant REQUEST_COMPLETED u4)
(define-constant REQUEST_CANCELLED u5)

;; priority levels
(define-constant PRIORITY_LOW u1)
(define-constant PRIORITY_MEDIUM u2)
(define-constant PRIORITY_HIGH u3)
(define-constant PRIORITY_EMERGENCY u4)

;; service provider status
(define-constant PROVIDER_ACTIVE u1)
(define-constant PROVIDER_INACTIVE u2)
(define-constant PROVIDER_SUSPENDED u3)

;; building system status
(define-constant SYSTEM_OPERATIONAL u1)
(define-constant SYSTEM_MAINTENANCE u2)
(define-constant SYSTEM_DOWN u3)

;; data maps
(define-map maintenance-requests
  { request-id: uint }
  {
    property-id: uint,
    tenant: principal,
    request-type: (string-ascii 100),
    description: (string-ascii 500),
    priority: uint,
    status: uint,
    submitted-at: uint,
    assigned-provider: (optional principal),
    estimated-cost: uint,
    actual-cost: uint,
    completion-date: (optional uint),
    tenant-rating: (optional uint)
  }
)

(define-map service-providers
  { provider: principal }
  {
    name: (string-ascii 100),
    specialty: (string-ascii 100),
    contact-info: (string-ascii 200),
    rating: uint,
    total-jobs: uint,
    completed-jobs: uint,
    status: uint,
    hourly-rate: uint,
    availability: uint,
    certification: (string-ascii 200)
  }
)

(define-map building-systems
  { property-id: uint, system-type: (string-ascii 50) }
  {
    system-name: (string-ascii 100),
    status: uint,
    last-maintenance: uint,
    next-maintenance: uint,
    maintenance-cost: uint,
    efficiency-rating: uint,
    warranty-expiry: uint,
    service-provider: (optional principal)
  }
)

(define-map tenant-satisfaction
  { property-id: uint, tenant: principal }
  {
    overall-rating: uint,
    maintenance-rating: uint,
    response-time-rating: uint,
    service-quality-rating: uint,
    feedback: (string-ascii 300),
    last-updated: uint,
    total-requests: uint
  }
)

(define-map service-assignments
  { request-id: uint }
  {
    provider: principal,
    assigned-at: uint,
    estimated-completion: uint,
    work-started: (optional uint),
    progress-notes: (string-ascii 300),
    materials-cost: uint,
    labor-hours: uint
  }
)

(define-map property-metrics
  { property-id: uint }
  {
    total-requests: uint,
    completed-requests: uint,
    average-response-time: uint,
    maintenance-budget: uint,
    spent-budget: uint,
    tenant-satisfaction-score: uint,
    operational-efficiency: uint,
    last-updated: uint
  }
)

;; counters
(define-data-var next-request-id uint u1)

;; private functions
(define-private (is-authorized (caller principal))
  (or (is-eq caller CONTRACT_OWNER) (is-eq caller tx-sender))
)

(define-private (calculate-response-time (submitted-at uint) (assigned-at uint))
  (if (> assigned-at submitted-at)
    (- assigned-at submitted-at)
    u0
  )
)

(define-private (update-provider-rating (provider principal) (new-rating uint))
  (match (map-get? service-providers { provider: provider })
    provider-data (
      let (
        (current-rating (get rating provider-data))
        (total-jobs (get total-jobs provider-data))
        (updated-rating (if (> total-jobs u0)
          (/ (+ (* current-rating total-jobs) new-rating) (+ total-jobs u1))
          new-rating
        ))
      )
      (map-set service-providers
        { provider: provider }
        (merge provider-data { rating: updated-rating })
      )
      true
    )
    false
  )
)

(define-private (update-property-metrics (property-id uint))
  (begin
    (map-set property-metrics
      { property-id: property-id }
      {
        total-requests: u1,
        completed-requests: u0,
        average-response-time: u0,
        maintenance-budget: u0,
        spent-budget: u0,
        tenant-satisfaction-score: u0,
        operational-efficiency: u100,
        last-updated: (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1)))
      }
    )
    true
  )
)

;; public functions

;; Submit a maintenance request
(define-public (submit-maintenance-request
  (property-id uint)
  (request-type (string-ascii 100))
  (description (string-ascii 500))
  (priority uint)
)
  (let (
    (request-id (var-get next-request-id))
    (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
  )
    (asserts! (<= priority PRIORITY_EMERGENCY) ERR_INVALID_STATUS)
    (asserts! (>= priority PRIORITY_LOW) ERR_INVALID_STATUS)
    
    ;; Create the maintenance request
    (map-set maintenance-requests
      { request-id: request-id }
      {
        property-id: property-id,
        tenant: tx-sender,
        request-type: request-type,
        description: description,
        priority: priority,
        status: REQUEST_SUBMITTED,
        submitted-at: current-time,
        assigned-provider: none,
        estimated-cost: u0,
        actual-cost: u0,
        completion-date: none,
        tenant-rating: none
      }
    )
    
    ;; Update property metrics
    (update-property-metrics property-id)
    
    ;; Increment request counter
    (var-set next-request-id (+ request-id u1))
    
    (ok request-id)
  )
)

;; Coordinate service by assigning provider to request
(define-public (coordinate-service
  (request-id uint)
  (provider principal)
  (estimated-completion uint)
  (estimated-cost uint)
)
  (let (
    (request-data (unwrap! (map-get? maintenance-requests { request-id: request-id }) ERR_REQUEST_NOT_FOUND))
    (provider-data (unwrap! (map-get? service-providers { provider: provider }) ERR_PROVIDER_NOT_FOUND))
    (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
  )
    (asserts! (is-authorized tx-sender) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status request-data) REQUEST_SUBMITTED) ERR_ALREADY_ASSIGNED)
    (asserts! (is-eq (get status provider-data) PROVIDER_ACTIVE) ERR_PROVIDER_NOT_FOUND)
    (asserts! (> (get availability provider-data) u0) ERR_PROVIDER_NOT_FOUND)
    
    ;; Update request status and assign provider
    (map-set maintenance-requests
      { request-id: request-id }
      (merge request-data {
        status: REQUEST_ASSIGNED,
        assigned-provider: (some provider),
        estimated-cost: estimated-cost
      })
    )
    
    ;; Create service assignment record
    (map-set service-assignments
      { request-id: request-id }
      {
        provider: provider,
        assigned-at: current-time,
        estimated-completion: estimated-completion,
        work-started: none,
        progress-notes: "",
        materials-cost: u0,
        labor-hours: u0
      }
    )
    
    ;; Update provider job count
    (map-set service-providers
      { provider: provider }
      (merge provider-data {
        total-jobs: (+ (get total-jobs provider-data) u1)
      })
    )
    
    (ok true)
  )
)

;; Track completion of service request
(define-public (track-completion
  (request-id uint)
  (actual-cost uint)
  (materials-cost uint)
  (labor-hours uint)
  (completion-notes (string-ascii 300))
)
  (let (
    (request-data (unwrap! (map-get? maintenance-requests { request-id: request-id }) ERR_REQUEST_NOT_FOUND))
    (assignment-data (unwrap! (map-get? service-assignments { request-id: request-id }) ERR_REQUEST_NOT_FOUND))
    (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    (provider (get provider assignment-data))
  )
    (asserts! (or (is-authorized tx-sender) (is-eq tx-sender provider)) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status request-data) REQUEST_ASSIGNED) ERR_INVALID_STATUS)
    
    ;; Update request to completed
    (map-set maintenance-requests
      { request-id: request-id }
      (merge request-data {
        status: REQUEST_COMPLETED,
        actual-cost: actual-cost,
        completion-date: (some current-time)
      })
    )
    
    ;; Update assignment with completion details
    (map-set service-assignments
      { request-id: request-id }
      (merge assignment-data {
        progress-notes: completion-notes,
        materials-cost: materials-cost,
        labor-hours: labor-hours
      })
    )
    
    ;; Update provider completed jobs count
    (match (map-get? service-providers { provider: provider })
      provider-data (
        map-set service-providers
          { provider: provider }
          (merge provider-data {
            completed-jobs: (+ (get completed-jobs provider-data) u1)
          })
      )
      false
    )
    
    ;; Update property metrics
    (update-property-metrics (get property-id request-data))
    
    (ok true)
  )
)

;; Optimize building operations
(define-public (optimize-operations
  (property-id uint)
  (system-type (string-ascii 50))
  (efficiency-improvement uint)
  (maintenance-schedule uint)
)
  (let (
    (system-key { property-id: property-id, system-type: system-type })
    (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
  )
    (asserts! (is-authorized tx-sender) ERR_UNAUTHORIZED)
    (asserts! (<= efficiency-improvement u100) ERR_INVALID_AMOUNT)
    
    (match (map-get? building-systems system-key)
      system-data (
        ;; Update existing system
        map-set building-systems
          system-key
          (merge system-data {
            efficiency-rating: efficiency-improvement,
            next-maintenance: (+ current-time maintenance-schedule),
            last-maintenance: current-time
          })
      )
      ;; Create new system record
      (map-set building-systems
        system-key
        {
          system-name: system-type,
          status: SYSTEM_OPERATIONAL,
          last-maintenance: current-time,
          next-maintenance: (+ current-time maintenance-schedule),
          maintenance-cost: u0,
          efficiency-rating: efficiency-improvement,
          warranty-expiry: (+ current-time u31536000), ;; 1 year from now
          service-provider: none
        }
      )
    )
    
    (ok true)
  )
)

;; Measure and update tenant satisfaction
(define-public (measure-satisfaction
  (property-id uint)
  (overall-rating uint)
  (maintenance-rating uint)
  (response-time-rating uint)
  (service-quality-rating uint)
  (feedback (string-ascii 300))
)
  (let (
    (satisfaction-key { property-id: property-id, tenant: tx-sender })
    (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
  )
    (asserts! (<= overall-rating u5) ERR_INVALID_RATING)
    (asserts! (>= overall-rating u1) ERR_INVALID_RATING)
    (asserts! (<= maintenance-rating u5) ERR_INVALID_RATING)
    (asserts! (>= maintenance-rating u1) ERR_INVALID_RATING)
    
    (match (map-get? tenant-satisfaction satisfaction-key)
      existing-satisfaction (
        ;; Update existing satisfaction record
        map-set tenant-satisfaction
          satisfaction-key
          (merge existing-satisfaction {
            overall-rating: overall-rating,
            maintenance-rating: maintenance-rating,
            response-time-rating: response-time-rating,
            service-quality-rating: service-quality-rating,
            feedback: feedback,
            last-updated: current-time,
            total-requests: (+ (get total-requests existing-satisfaction) u1)
          })
      )
      ;; Create new satisfaction record
      (map-set tenant-satisfaction
        satisfaction-key
        {
          overall-rating: overall-rating,
          maintenance-rating: maintenance-rating,
          response-time-rating: response-time-rating,
          service-quality-rating: service-quality-rating,
          feedback: feedback,
          last-updated: current-time,
          total-requests: u1
        }
      )
    )
    
    (ok true)
  )
)

;; Register a new service provider
(define-public (register-service-provider
  (provider principal)
  (name (string-ascii 100))
  (specialty (string-ascii 100))
  (contact-info (string-ascii 200))
  (hourly-rate uint)
  (certification (string-ascii 200))
)
  (let (
    (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
  )
    (asserts! (is-authorized tx-sender) ERR_UNAUTHORIZED)
    (asserts! (> hourly-rate u0) ERR_INVALID_AMOUNT)
    
    (map-set service-providers
      { provider: provider }
      {
        name: name,
        specialty: specialty,
        contact-info: contact-info,
        rating: u0,
        total-jobs: u0,
        completed-jobs: u0,
        status: PROVIDER_ACTIVE,
        hourly-rate: hourly-rate,
        availability: u1,
        certification: certification
      }
    )
    
    (ok true)
  )
)

;; Update service provider availability
(define-public (update-provider-availability (provider principal) (available uint))
  (let (
    (provider-data (unwrap! (map-get? service-providers { provider: provider }) ERR_PROVIDER_NOT_FOUND))
  )
    (asserts! (or (is-authorized tx-sender) (is-eq tx-sender provider)) ERR_UNAUTHORIZED)
    
    (map-set service-providers
      { provider: provider }
      (merge provider-data { availability: available })
    )
    
    (ok true)
  )
)

;; Rate a completed service
(define-public (rate-service (request-id uint) (rating uint))
  (let (
    (request-data (unwrap! (map-get? maintenance-requests { request-id: request-id }) ERR_REQUEST_NOT_FOUND))
    (assignment-data (unwrap! (map-get? service-assignments { request-id: request-id }) ERR_REQUEST_NOT_FOUND))
  )
    (asserts! (is-eq tx-sender (get tenant request-data)) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status request-data) REQUEST_COMPLETED) ERR_INVALID_STATUS)
    (asserts! (<= rating u5) ERR_INVALID_RATING)
    (asserts! (>= rating u1) ERR_INVALID_RATING)
    
    ;; Update request with tenant rating
    (map-set maintenance-requests
      { request-id: request-id }
      (merge request-data { tenant-rating: (some rating) })
    )
    
    ;; Update provider rating
    (update-provider-rating (get provider assignment-data) rating)
    
    (ok true)
  )
)

;; Read-only functions
(define-read-only (get-maintenance-request (request-id uint))
  (map-get? maintenance-requests { request-id: request-id })
)

(define-read-only (get-service-provider (provider principal))
  (map-get? service-providers { provider: provider })
)

(define-read-only (get-building-system (property-id uint) (system-type (string-ascii 50)))
  (map-get? building-systems { property-id: property-id, system-type: system-type })
)

(define-read-only (get-tenant-satisfaction (property-id uint) (tenant principal))
  (map-get? tenant-satisfaction { property-id: property-id, tenant: tenant })
)

(define-read-only (get-service-assignment (request-id uint))
  (map-get? service-assignments { request-id: request-id })
)

(define-read-only (get-property-metrics (property-id uint))
  (map-get? property-metrics { property-id: property-id })
)
