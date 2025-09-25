;; SolarPay - Device Management Contract
;; Manages solar devices, usage tracking, and device controls for pay-as-you-go system

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-DEVICE-NOT-FOUND (err u201))
(define-constant ERR-INVALID-DEVICE-ID (err u202))
(define-constant ERR-DEVICE-ALREADY-EXISTS (err u203))
(define-constant ERR-DEVICE-INACTIVE (err u204))
(define-constant ERR-INSUFFICIENT-CREDITS (err u205))
(define-constant ERR-INVALID-PARAMETERS (err u206))
(define-constant ERR-USER-NOT-AUTHORIZED (err u207))
(define-constant ERR-DEVICE-MAINTENANCE (err u208))
(define-constant ERR-INVALID-LOCATION (err u209))

;; Contract owner and operators
(define-constant CONTRACT-OWNER tx-sender)
(define-constant DEVICE-ID-MAX-LENGTH u64)
(define-constant LOCATION-MAX-LENGTH u100)

;; System configuration
(define-data-var total-devices uint u0)
(define-data-var active-devices uint u0)
(define-data-var total-energy-generated uint u0)
(define-data-var total-energy-consumed uint u0)
(define-data-var maintenance-mode bool false)

;; Device information structure
(define-map solar-devices (string-utf8 64) {
  owner: principal,
  device-type: (string-utf8 50),
  capacity: uint, ;; in watts
  location: (string-utf8 100),
  installation-date: uint,
  last-maintenance: uint,
  status: (string-utf8 20), ;; active, inactive, maintenance, decommissioned
  energy-generated: uint,
  energy-consumed: uint,
  operating-hours: uint,
  efficiency-rating: uint ;; percentage (0-10000 for 0.00% to 100.00%)
})

;; Device authorization - who can control the device
(define-map device-authorization (string-utf8 64) {
  authorized-users: (list 10 principal),
  operators: (list 5 principal),
  access-level: (string-utf8 20)
})

;; Device usage sessions
(define-map device-sessions { device-id: (string-utf8 64), session-id: uint } {
  user: principal,
  start-time: uint,
  end-time: (optional uint),
  energy-used: uint,
  credits-consumed: uint,
  session-type: (string-utf8 30)
})

;; Device performance metrics
(define-map device-metrics { device-id: (string-utf8 64), metric-id: uint } {
  timestamp: uint,
  power-output: uint,
  battery-level: uint,
  temperature: uint,
  voltage: uint,
  current: uint
})

;; Device maintenance records
(define-map maintenance-records { device-id: (string-utf8 64), maintenance-id: uint } {
  technician: principal,
  maintenance-type: (string-utf8 50),
  timestamp: uint,
  description: (string-utf8 500),
  cost: uint,
  next-maintenance-due: uint
})

;; Session counters
(define-map session-counters (string-utf8 64) uint)
(define-map metric-counters (string-utf8 64) uint)
(define-map maintenance-counters (string-utf8 64) uint)

;; Authorized operators list
(define-map authorized-operators principal bool)

;; Events for device activities
(define-private (emit-device-registered (device-id (string-utf8 64)) (owner principal))
  (print { event: "device-registered", device-id: device-id, owner: owner, timestamp: stacks-block-height })
)

(define-private (emit-device-activated (device-id (string-utf8 64)) (user principal))
  (print { event: "device-activated", device-id: device-id, user: user, timestamp: stacks-block-height })
)

(define-private (emit-device-deactivated (device-id (string-utf8 64)) (reason (string-utf8 50)))
  (print { event: "device-deactivated", device-id: device-id, reason: reason, timestamp: stacks-block-height })
)

(define-private (emit-energy-generated (device-id (string-utf8 64)) (amount uint))
  (print { event: "energy-generated", device-id: device-id, amount: amount, timestamp: stacks-block-height })
)

;; Read-only functions
(define-read-only (get-device-info (device-id (string-utf8 64)))
  (map-get? solar-devices device-id)
)

(define-read-only (get-device-authorization (device-id (string-utf8 64)))
  (map-get? device-authorization device-id)
)

(define-read-only (get-device-session (device-id (string-utf8 64)) (session-id uint))
  (map-get? device-sessions { device-id: device-id, session-id: session-id })
)

(define-read-only (get-device-metrics (device-id (string-utf8 64)) (metric-id uint))
  (map-get? device-metrics { device-id: device-id, metric-id: metric-id })
)

(define-read-only (get-maintenance-record (device-id (string-utf8 64)) (maintenance-id uint))
  (map-get? maintenance-records { device-id: device-id, maintenance-id: maintenance-id })
)

(define-read-only (get-system-stats)
  {
    total-devices: (var-get total-devices),
    active-devices: (var-get active-devices),
    total-energy-generated: (var-get total-energy-generated),
    total-energy-consumed: (var-get total-energy-consumed),
    maintenance-mode: (var-get maintenance-mode)
  }
)

(define-read-only (is-device-active (device-id (string-utf8 64)))
  (match (get-device-info device-id)
    device (is-eq (get status device) u"active")
    false
  )
)

(define-read-only (is-user-authorized (device-id (string-utf8 64)) (user principal))
  (match (get-device-authorization device-id)
    auth (is-some (index-of (get authorized-users auth) user))
    false
  )
)

;; Device registration
(define-public (register-device 
                (device-id (string-utf8 64))
                (device-type (string-utf8 50))
                (capacity uint)
                (location (string-utf8 100)))
  (let ((existing-device (get-device-info device-id)))
    ;; Validate inputs
    (asserts! (is-none existing-device) ERR-DEVICE-ALREADY-EXISTS)
    (asserts! (> (len device-id) u0) ERR-INVALID-DEVICE-ID)
    (asserts! (<= (len device-id) DEVICE-ID-MAX-LENGTH) ERR-INVALID-DEVICE-ID)
    (asserts! (> capacity u0) ERR-INVALID-PARAMETERS)
    (asserts! (<= (len location) LOCATION-MAX-LENGTH) ERR-INVALID-LOCATION)
    
    ;; Register the device
    (map-set solar-devices device-id {
      owner: tx-sender,
      device-type: device-type,
      capacity: capacity,
      location: location,
      installation-date: stacks-block-height,
      last-maintenance: stacks-block-height,
      status: u"active",
      energy-generated: u0,
      energy-consumed: u0,
      operating-hours: u0,
      efficiency-rating: u9500 ;; Default 95% efficiency
    })
    
    ;; Set initial authorization
    (map-set device-authorization device-id {
      authorized-users: (list tx-sender),
      operators: (list tx-sender),
      access-level: u"full"
    })
    
    ;; Initialize counters
    (map-set session-counters device-id u0)
    (map-set metric-counters device-id u0)
    (map-set maintenance-counters device-id u0)
    
    ;; Update system stats
    (var-set total-devices (+ (var-get total-devices) u1))
    (var-set active-devices (+ (var-get active-devices) u1))
    
    ;; Emit event
    (emit-device-registered device-id tx-sender)
    
    (ok true)
  )
)

;; Start energy usage session
(define-public (start-session (device-id (string-utf8 64)) (session-type (string-utf8 30)))
  (let ((device (unwrap! (get-device-info device-id) ERR-DEVICE-NOT-FOUND))
        (session-id (+ (default-to u0 (map-get? session-counters device-id)) u1)))
    
    ;; Validate session start
    (asserts! (is-eq (get status device) u"active") ERR-DEVICE-INACTIVE)
    (asserts! (is-user-authorized device-id tx-sender) ERR-USER-NOT-AUTHORIZED)
    (asserts! (not (var-get maintenance-mode)) ERR-DEVICE-MAINTENANCE)
    
    ;; Create session record
    (map-set device-sessions { device-id: device-id, session-id: session-id } {
      user: tx-sender,
      start-time: stacks-block-height,
      end-time: none,
      energy-used: u0,
      credits-consumed: u0,
      session-type: session-type
    })
    
    ;; Update session counter
    (map-set session-counters device-id session-id)
    
    ;; Emit activation event
    (emit-device-activated device-id tx-sender)
    
    (ok session-id)
  )
)

;; End energy usage session
(define-public (end-session (device-id (string-utf8 64)) (session-id uint) (energy-used uint) (credits-consumed uint))
  (let ((device (unwrap! (get-device-info device-id) ERR-DEVICE-NOT-FOUND))
        (session (unwrap! (get-device-session device-id session-id) ERR-DEVICE-NOT-FOUND)))
    
    ;; Validate session end
    (asserts! (is-eq (get user session) tx-sender) ERR-USER-NOT-AUTHORIZED)
    (asserts! (is-none (get end-time session)) ERR-INVALID-PARAMETERS)
    
    ;; Update session record
    (map-set device-sessions { device-id: device-id, session-id: session-id } (merge session {
      end-time: (some stacks-block-height),
      energy-used: energy-used,
      credits-consumed: credits-consumed
    }))
    
    ;; Update device energy consumption
    (map-set solar-devices device-id (merge device {
      energy-consumed: (+ (get energy-consumed device) energy-used),
      operating-hours: (+ (get operating-hours device) u1)
    }))
    
    ;; Update system stats
    (var-set total-energy-consumed (+ (var-get total-energy-consumed) energy-used))
    
    (print { event: "session-ended", device-id: device-id, session-id: session-id, energy-used: energy-used, timestamp: stacks-block-height })
    
    (ok true)
  )
)

;; Record energy generation
(define-public (record-energy-generation (device-id (string-utf8 64)) (energy-amount uint))
  (let ((device (unwrap! (get-device-info device-id) ERR-DEVICE-NOT-FOUND)))
    
    ;; Only device owner or authorized operators can record generation
    (asserts! (or (is-eq tx-sender (get owner device))
                  (is-user-authorized device-id tx-sender)
                  (default-to false (map-get? authorized-operators tx-sender)))
              ERR-USER-NOT-AUTHORIZED)
    
    (asserts! (> energy-amount u0) ERR-INVALID-PARAMETERS)
    
    ;; Update device energy generation
    (map-set solar-devices device-id (merge device {
      energy-generated: (+ (get energy-generated device) energy-amount)
    }))
    
    ;; Update system stats
    (var-set total-energy-generated (+ (var-get total-energy-generated) energy-amount))
    
    ;; Emit event
    (emit-energy-generated device-id energy-amount)
    
    (ok true)
  )
)

;; Record device performance metrics
(define-public (record-metrics 
                (device-id (string-utf8 64))
                (power-output uint)
                (battery-level uint)
                (temperature uint)
                (voltage uint)
                (current uint))
  (let ((device (unwrap! (get-device-info device-id) ERR-DEVICE-NOT-FOUND))
        (metric-id (+ (default-to u0 (map-get? metric-counters device-id)) u1)))
    
    ;; Only authorized users can record metrics
    (asserts! (or (is-eq tx-sender (get owner device))
                  (is-user-authorized device-id tx-sender)
                  (default-to false (map-get? authorized-operators tx-sender)))
              ERR-USER-NOT-AUTHORIZED)
    
    ;; Record metrics
    (map-set device-metrics { device-id: device-id, metric-id: metric-id } {
      timestamp: stacks-block-height,
      power-output: power-output,
      battery-level: battery-level,
      temperature: temperature,
      voltage: voltage,
      current: current
    })
    
    ;; Update metric counter
    (map-set metric-counters device-id metric-id)
    
    (ok metric-id)
  )
)

;; Add authorized user to device
(define-public (authorize-user (device-id (string-utf8 64)) (user principal))
  (let ((device (unwrap! (get-device-info device-id) ERR-DEVICE-NOT-FOUND))
        (auth (unwrap! (get-device-authorization device-id) ERR-DEVICE-NOT-FOUND)))
    
    ;; Only device owner can authorize users
    (asserts! (is-eq tx-sender (get owner device)) ERR-USER-NOT-AUTHORIZED)
    
    ;; Add user to authorized list if not already present
    (let ((current-users (get authorized-users auth)))
      (if (is-none (index-of current-users user))
          (map-set device-authorization device-id (merge auth {
            authorized-users: (unwrap! (as-max-len? (append current-users user) u10) ERR-INVALID-PARAMETERS)
          }))
          false))
    
    (print { event: "user-authorized", device-id: device-id, user: user, timestamp: stacks-block-height })
    
    (ok true)
  )
)

;; Device maintenance
(define-public (schedule-maintenance 
                (device-id (string-utf8 64))
                (maintenance-type (string-utf8 50))
                (description (string-utf8 500))
                (estimated-cost uint))
  (let ((device (unwrap! (get-device-info device-id) ERR-DEVICE-NOT-FOUND))
        (maintenance-id (+ (default-to u0 (map-get? maintenance-counters device-id)) u1)))
    
    ;; Only device owner or operators can schedule maintenance
    (asserts! (or (is-eq tx-sender (get owner device))
                  (default-to false (map-get? authorized-operators tx-sender)))
              ERR-USER-NOT-AUTHORIZED)
    
    ;; Record maintenance
    (map-set maintenance-records { device-id: device-id, maintenance-id: maintenance-id } {
      technician: tx-sender,
      maintenance-type: maintenance-type,
      timestamp: stacks-block-height,
      description: description,
      cost: estimated-cost,
      next-maintenance-due: (+ stacks-block-height u4320) ;; Approximately 30 days
    })
    
    ;; Update device maintenance timestamp
    (map-set solar-devices device-id (merge device {
      last-maintenance: stacks-block-height,
      status: u"maintenance"
    }))
    
    ;; Update maintenance counter
    (map-set maintenance-counters device-id maintenance-id)
    
    (print { event: "maintenance-scheduled", device-id: device-id, maintenance-id: maintenance-id, timestamp: stacks-block-height })
    
    (ok maintenance-id)
  )
)

;; Administrative functions
(define-public (add-operator (operator principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (map-set authorized-operators operator true)
    (ok true)
  )
)

(define-public (set-maintenance-mode (enabled bool))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (var-set maintenance-mode enabled)
    (ok true)
  )
)

;; Update device status
(define-public (update-device-status (device-id (string-utf8 64)) (new-status (string-utf8 20)))
  (let ((device (unwrap! (get-device-info device-id) ERR-DEVICE-NOT-FOUND)))
    
    ;; Only device owner or operators can update status
    (asserts! (or (is-eq tx-sender (get owner device))
                  (default-to false (map-get? authorized-operators tx-sender)))
              ERR-USER-NOT-AUTHORIZED)
    
    ;; Update device status
    (map-set solar-devices device-id (merge device {
      status: new-status
    }))
    
    ;; Update active device count
    (if (is-eq new-status u"active")
        (var-set active-devices (+ (var-get active-devices) u1))
        (var-set active-devices (- (var-get active-devices) u1)))
    
    (print { event: "device-status-updated", device-id: device-id, new-status: new-status, timestamp: stacks-block-height })
    
    (ok true)
  )
)

;; Get session count for device
(define-read-only (get-session-count (device-id (string-utf8 64)))
  (default-to u0 (map-get? session-counters device-id))
)

;; Get metric count for device
(define-read-only (get-metric-count (device-id (string-utf8 64)))
  (default-to u0 (map-get? metric-counters device-id))
)

