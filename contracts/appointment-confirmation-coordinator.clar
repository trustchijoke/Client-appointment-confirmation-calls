;; Appointment Confirmation Coordinator
;; Contact clients for confirmation, document responses, reschedule openings, reduce no-shows, and optimize appointment schedules

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-input (err u103))
(define-constant err-invalid-status (err u104))
(define-constant err-already-exists (err u105))
(define-constant err-past-appointment (err u106))

;; Appointment status constants
(define-constant status-pending u1)
(define-constant status-confirmed u2)
(define-constant status-cancelled u3)
(define-constant status-no-show u4)
(define-constant status-completed u5)
(define-constant status-rescheduled u6)

;; Confirmation method constants
(define-constant method-phone u1)
(define-constant method-sms u2)
(define-constant method-email u3)
(define-constant method-app u4)

;; Response type constants
(define-constant response-confirmed u1)
(define-constant response-cancelled u2)
(define-constant response-reschedule u3)
(define-constant response-no-response u4)

;; Data Variables
(define-data-var appointment-counter uint u0)
(define-data-var confirmation-attempt-counter uint u0)
(define-data-var client-counter uint u0)
(define-data-var staff-counter uint u0)
(define-data-var confirmation-window-hours uint u48) ;; Default 48 hours before appointment

;; Data Maps

;; Client registry
(define-map clients
  { client-id: principal }
  {
    name: (string-ascii 100),
    phone: (string-ascii 20),
    email: (string-ascii 100),
    total-appointments: uint,
    confirmed-appointments: uint,
    no-shows: uint,
    cancellations: uint,
    registered-date: uint,
    is-active: bool
  }
)

;; Staff registry
(define-map staff-members
  { staff-id: principal }
  {
    name: (string-ascii 100),
    role: (string-ascii 50),
    can-manage-appointments: bool,
    registered-date: uint,
    is-active: bool
  }
)

;; Appointments
(define-map appointments
  { appointment-id: uint }
  {
    client-id: principal,
    staff-id: principal,
    appointment-date: uint,
    service-type: (string-ascii 100),
    status: uint,
    created-date: uint,
    last-updated: uint,
    notes: (string-utf8 500),
    requires-confirmation: bool
  }
)

;; Confirmation attempts
(define-map confirmation-attempts
  { attempt-id: uint }
  {
    appointment-id: uint,
    method: uint,
    attempted-by: principal,
    attempt-date: uint,
    response-type: uint,
    response-date: (optional uint),
    notes: (string-utf8 300)
  }
)

;; Practice statistics
(define-map practice-stats
  { stat-key: (string-ascii 20) }
  {
    total-appointments: uint,
    confirmed-appointments: uint,
    no-shows: uint,
    cancellations: uint,
    confirmation-rate: uint,
    attendance-rate: uint,
    last-updated: uint
  }
)

;; Read-only functions

;; Get client details
(define-read-only (get-client (client-id principal))
  (ok (map-get? clients { client-id: client-id }))
)

;; Get staff member details
(define-read-only (get-staff-member (staff-id principal))
  (ok (map-get? staff-members { staff-id: staff-id }))
)

;; Get appointment details
(define-read-only (get-appointment (appointment-id uint))
  (ok (map-get? appointments { appointment-id: appointment-id }))
)

;; Get confirmation attempt details
(define-read-only (get-confirmation-attempt (attempt-id uint))
  (ok (map-get? confirmation-attempts { attempt-id: attempt-id }))
)

;; Get practice statistics
(define-read-only (get-practice-stats)
  (ok (map-get? practice-stats { stat-key: "main" }))
)

;; Calculate client reliability score (0-100)
(define-read-only (get-client-reliability (client-id principal))
  (match (map-get? clients { client-id: client-id })
    client-data
      (if (> (get total-appointments client-data) u0)
        (ok (/ (* (- (get total-appointments client-data) (get no-shows client-data)) u100) 
               (get total-appointments client-data)))
        (ok u100) ;; New clients start with 100% reliability
      )
    err-not-found
  )
)

;; Get counters
(define-read-only (get-appointment-counter)
  (ok (var-get appointment-counter))
)

(define-read-only (get-confirmation-window)
  (ok (var-get confirmation-window-hours))
)

;; Public functions

;; Register client
(define-public (register-client
  (client-id principal)
  (name (string-ascii 100))
  (phone (string-ascii 20))
  (email (string-ascii 100)))
  (begin
    (asserts! (or (is-eq tx-sender contract-owner) 
                  (is-some (map-get? staff-members { staff-id: tx-sender }))) 
              err-unauthorized)
    (asserts! (is-none (map-get? clients { client-id: client-id })) err-already-exists)
    
    (map-set clients
      { client-id: client-id }
      {
        name: name,
        phone: phone,
        email: email,
        total-appointments: u0,
        confirmed-appointments: u0,
        no-shows: u0,
        cancellations: u0,
        registered-date: block-height,
        is-active: true
      }
    )
    (var-set client-counter (+ (var-get client-counter) u1))
    (ok true)
  )
)

;; Register staff member
(define-public (register-staff
  (staff-id principal)
  (name (string-ascii 100))
  (role (string-ascii 50))
  (can-manage bool))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set staff-members
      { staff-id: staff-id }
      {
        name: name,
        role: role,
        can-manage-appointments: can-manage,
        registered-date: block-height,
        is-active: true
      }
    )
    (var-set staff-counter (+ (var-get staff-counter) u1))
    (ok true)
  )
)

;; Create appointment
(define-public (create-appointment
  (client-id principal)
  (staff-id principal)
  (appointment-date uint)
  (service-type (string-ascii 100))
  (requires-confirmation bool)
  (notes (string-utf8 500)))
  (let
    (
      (appointment-id (+ (var-get appointment-counter) u1))
      (staff-data (unwrap! (map-get? staff-members { staff-id: tx-sender }) err-unauthorized))
    )
    
    (asserts! (get can-manage-appointments staff-data) err-unauthorized)
    (asserts! (is-some (map-get? clients { client-id: client-id })) err-not-found)
    (asserts! (> appointment-date block-height) err-past-appointment)
    
    (map-set appointments
      { appointment-id: appointment-id }
      {
        client-id: client-id,
        staff-id: staff-id,
        appointment-date: appointment-date,
        service-type: service-type,
        status: status-pending,
        created-date: block-height,
        last-updated: block-height,
        notes: notes,
        requires-confirmation: requires-confirmation
      }
    )
    
    (var-set appointment-counter appointment-id)
    (ok appointment-id)
  )
)

;; Record confirmation attempt
(define-public (record-confirmation-attempt
  (appointment-id uint)
  (method uint)
  (response-type uint)
  (notes (string-utf8 300)))
  (let
    (
      (attempt-id (+ (var-get confirmation-attempt-counter) u1))
      (appointment-data (unwrap! (map-get? appointments { appointment-id: appointment-id }) err-not-found))
      (staff-data (unwrap! (map-get? staff-members { staff-id: tx-sender }) err-unauthorized))
      (client-data (unwrap! (map-get? clients { client-id: (get client-id appointment-data) }) err-not-found))
    )
    
    (asserts! (get is-active staff-data) err-unauthorized)
    (asserts! (<= method method-app) err-invalid-input)
    (asserts! (<= response-type response-no-response) err-invalid-input)
    (asserts! (is-eq (get status appointment-data) status-pending) err-invalid-status)
    
    ;; Record confirmation attempt
    (map-set confirmation-attempts
      { attempt-id: attempt-id }
      {
        appointment-id: appointment-id,
        method: method,
        attempted-by: tx-sender,
        attempt-date: block-height,
        response-type: response-type,
        response-date: (if (not (is-eq response-type response-no-response)) 
                          (some block-height) 
                          none),
        notes: notes
      }
    )
    
    ;; Update appointment status based on response
    (if (is-eq response-type response-confirmed)
      (begin
        (map-set appointments
          { appointment-id: appointment-id }
          (merge appointment-data {
            status: status-confirmed,
            last-updated: block-height
          })
        )
        (map-set clients
          { client-id: (get client-id appointment-data) }
          (merge client-data {
            confirmed-appointments: (+ (get confirmed-appointments client-data) u1)
          })
        )
      )
      (if (is-eq response-type response-cancelled)
        (begin
          (map-set appointments
            { appointment-id: appointment-id }
            (merge appointment-data {
              status: status-cancelled,
              last-updated: block-height
            })
          )
          (map-set clients
            { client-id: (get client-id appointment-data) }
            (merge client-data {
              cancellations: (+ (get cancellations client-data) u1)
            })
          )
        )
        true ;; No status change for reschedule or no-response
      )
    )
    
    (var-set confirmation-attempt-counter attempt-id)
    (ok attempt-id)
  )
)

;; Mark appointment as completed
(define-public (complete-appointment (appointment-id uint))
  (let
    (
      (appointment-data (unwrap! (map-get? appointments { appointment-id: appointment-id }) err-not-found))
      (staff-data (unwrap! (map-get? staff-members { staff-id: tx-sender }) err-unauthorized))
      (client-data (unwrap! (map-get? clients { client-id: (get client-id appointment-data) }) err-not-found))
    )
    
    (asserts! (get can-manage-appointments staff-data) err-unauthorized)
    (asserts! (or (is-eq (get status appointment-data) status-confirmed)
                  (is-eq (get status appointment-data) status-pending)) err-invalid-status)
    
    (map-set appointments
      { appointment-id: appointment-id }
      (merge appointment-data {
        status: status-completed,
        last-updated: block-height
      })
    )
    
    (map-set clients
      { client-id: (get client-id appointment-data) }
      (merge client-data {
        total-appointments: (+ (get total-appointments client-data) u1)
      })
    )
    
    (ok true)
  )
)

;; Mark appointment as no-show
(define-public (mark-no-show (appointment-id uint))
  (let
    (
      (appointment-data (unwrap! (map-get? appointments { appointment-id: appointment-id }) err-not-found))
      (staff-data (unwrap! (map-get? staff-members { staff-id: tx-sender }) err-unauthorized))
      (client-data (unwrap! (map-get? clients { client-id: (get client-id appointment-data) }) err-not-found))
    )
    
    (asserts! (get can-manage-appointments staff-data) err-unauthorized)
    (asserts! (or (is-eq (get status appointment-data) status-confirmed)
                  (is-eq (get status appointment-data) status-pending)) err-invalid-status)
    
    (map-set appointments
      { appointment-id: appointment-id }
      (merge appointment-data {
        status: status-no-show,
        last-updated: block-height
      })
    )
    
    (map-set clients
      { client-id: (get client-id appointment-data) }
      (merge client-data {
        total-appointments: (+ (get total-appointments client-data) u1),
        no-shows: (+ (get no-shows client-data) u1)
      })
    )
    
    (ok true)
  )
)

;; Update confirmation window
(define-public (update-confirmation-window (hours uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (and (> hours u0) (<= hours u168)) err-invalid-input) ;; Max 1 week
    
    (var-set confirmation-window-hours hours)
    (ok true)
  )
)

;; Cancel appointment
(define-public (cancel-appointment (appointment-id uint) (notes (string-utf8 300)))
  (let
    (
      (appointment-data (unwrap! (map-get? appointments { appointment-id: appointment-id }) err-not-found))
      (client-data (unwrap! (map-get? clients { client-id: (get client-id appointment-data) }) err-not-found))
    )
    
    (asserts! (or (is-eq tx-sender contract-owner)
                  (is-eq tx-sender (get client-id appointment-data))
                  (is-some (map-get? staff-members { staff-id: tx-sender }))) 
              err-unauthorized)
    (asserts! (or (is-eq (get status appointment-data) status-pending)
                  (is-eq (get status appointment-data) status-confirmed)) err-invalid-status)
    
    (map-set appointments
      { appointment-id: appointment-id }
      (merge appointment-data {
        status: status-cancelled,
        last-updated: block-height,
        notes: notes
      })
    )
    
    (map-set clients
      { client-id: (get client-id appointment-data) }
      (merge client-data {
        cancellations: (+ (get cancellations client-data) u1)
      })
    )
    
    (ok true)
  )
)

