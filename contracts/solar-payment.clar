;; SolarPay - Solar Payment Management Contract
;; Handles payments, credit management, and billing for solar pay-as-you-go system

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-INSUFFICIENT-FUNDS (err u101))
(define-constant ERR-INVALID-AMOUNT (err u102))
(define-constant ERR-USER-NOT-FOUND (err u103))
(define-constant ERR-INSUFFICIENT-CREDITS (err u104))
(define-constant ERR-PAYMENT-FAILED (err u105))
(define-constant ERR-INVALID-USER (err u106))
(define-constant ERR-ALREADY-REGISTERED (err u107))
(define-constant ERR-INVALID-RATE (err u108))
(define-constant ERR-DEVICE-NOT-FOUND (err u109))

;; Contract owner and configuration
(define-constant CONTRACT-OWNER tx-sender)
(define-constant MINIMUM-CREDIT-PURCHASE u1000000) ;; 1 STX minimum
(define-constant DEFAULT-CREDIT-RATE u100) ;; 1 STX = 100 credits

;; System configuration variables
(define-data-var credit-rate uint DEFAULT-CREDIT-RATE)
(define-data-var transaction-fee-rate uint u250) ;; 2.5% fee (250/10000)
(define-data-var total-users uint u0)
(define-data-var total-payments uint u0)
(define-data-var total-credits-issued uint u0)
(define-data-var system-revenue uint u0)

;; User account structure
(define-map user-accounts principal {
  registered: bool,
  credit-balance: uint,
  total-purchased: uint,
  total-consumed: uint,
  last-payment: uint,
  device-id: (optional (string-utf8 64)),
  status: (string-utf8 20)
})

;; Payment history tracking
(define-map payment-history { user: principal, payment-id: uint } {
  amount: uint,
  credits-received: uint,
  timestamp: uint,
  transaction-fee: uint
})

;; Credit consumption tracking
(define-map credit-usage { user: principal, usage-id: uint } {
  credits-used: uint,
  timestamp: uint,
  device-id: (string-utf8 64),
  usage-type: (string-utf8 50)
})

;; Device pricing configuration
(define-map device-rates (string-utf8 64) {
  credits-per-hour: uint,
  base-rate: uint,
  peak-multiplier: uint
})

;; Payment ID counter
(define-map payment-counters principal uint)

;; Usage ID counter
(define-map usage-counters principal uint)

;; Events for transparency
(define-private (emit-user-registered (user principal))
  (print { event: "user-registered", user: user, timestamp: stacks-block-height })
)

(define-private (emit-credits-purchased (user principal) (amount uint) (credits uint))
  (print { event: "credits-purchased", user: user, amount: amount, credits: credits, timestamp: stacks-block-height })
)

(define-private (emit-credits-consumed (user principal) (credits uint) (device-id (string-utf8 64)))
  (print { event: "credits-consumed", user: user, credits: credits, device-id: device-id, timestamp: stacks-block-height })
)

;; Read-only functions
(define-read-only (get-user-account (user principal))
  (map-get? user-accounts user)
)

(define-read-only (get-credit-balance (user principal))
  (match (get-user-account user)
    account (get credit-balance account)
    u0
  )
)

(define-read-only (get-payment-history (user principal) (payment-id uint))
  (map-get? payment-history { user: user, payment-id: payment-id })
)

(define-read-only (get-usage-history (user principal) (usage-id uint))
  (map-get? credit-usage { user: user, usage-id: usage-id })
)

(define-read-only (get-current-credit-rate)
  (var-get credit-rate)
)

(define-read-only (get-system-stats)
  {
    total-users: (var-get total-users),
    total-payments: (var-get total-payments),
    total-credits-issued: (var-get total-credits-issued),
    system-revenue: (var-get system-revenue),
    current-credit-rate: (var-get credit-rate),
    transaction-fee-rate: (var-get transaction-fee-rate)
  }
)

(define-read-only (calculate-credits-for-amount (amount uint))
  (let ((rate (var-get credit-rate))
        (fee-rate (var-get transaction-fee-rate))
        (fee-amount (/ (* amount fee-rate) u10000))
        (net-amount (- amount fee-amount)))
    (* net-amount rate)
  )
)

(define-read-only (get-device-rate (device-id (string-utf8 64)))
  (map-get? device-rates device-id)
)

;; User registration
(define-public (register-user (device-id (optional (string-utf8 64))))
  (let ((existing-account (get-user-account tx-sender)))
    (asserts! (is-none existing-account) ERR-ALREADY-REGISTERED)
    
    ;; Create new user account
    (map-set user-accounts tx-sender {
      registered: true,
      credit-balance: u0,
      total-purchased: u0,
      total-consumed: u0,
      last-payment: u0,
      device-id: device-id,
      status: u"active"
    })
    
    ;; Initialize counters
    (map-set payment-counters tx-sender u0)
    (map-set usage-counters tx-sender u0)
    
    ;; Update system stats
    (var-set total-users (+ (var-get total-users) u1))
    
    ;; Emit event
    (emit-user-registered tx-sender)
    
    (ok true)
  )
)

;; Purchase credits with STX
(define-public (purchase-credits (amount uint))
  (let ((user-account (unwrap! (get-user-account tx-sender) ERR-USER-NOT-FOUND))
        (fee-rate (var-get transaction-fee-rate))
        (fee-amount (/ (* amount fee-rate) u10000))
        (net-amount (- amount fee-amount))
        (credits-received (calculate-credits-for-amount amount))
        (payment-id (+ (default-to u0 (map-get? payment-counters tx-sender)) u1)))
    
    ;; Validate inputs
    (asserts! (>= amount MINIMUM-CREDIT-PURCHASE) ERR-INVALID-AMOUNT)
    (asserts! (get registered user-account) ERR-NOT-AUTHORIZED)
    
    ;; Transfer STX from user to contract
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    ;; Update user account
    (map-set user-accounts tx-sender (merge user-account {
      credit-balance: (+ (get credit-balance user-account) credits-received),
      total-purchased: (+ (get total-purchased user-account) amount),
      last-payment: stacks-block-height
    }))
    
    ;; Record payment history
    (map-set payment-history { user: tx-sender, payment-id: payment-id } {
      amount: amount,
      credits-received: credits-received,
      timestamp: stacks-block-height,
      transaction-fee: fee-amount
    })
    
    ;; Update counters
    (map-set payment-counters tx-sender payment-id)
    
    ;; Update system stats
    (var-set total-payments (+ (var-get total-payments) u1))
    (var-set total-credits-issued (+ (var-get total-credits-issued) credits-received))
    (var-set system-revenue (+ (var-get system-revenue) fee-amount))
    
    ;; Emit event
    (emit-credits-purchased tx-sender amount credits-received)
    
    (ok credits-received)
  )
)

;; Consume credits for energy usage
(define-public (consume-credits (credits uint) (device-id (string-utf8 64)) (usage-type (string-utf8 50)))
  (let ((user-account (unwrap! (get-user-account tx-sender) ERR-USER-NOT-FOUND))
        (current-balance (get credit-balance user-account))
        (usage-id (+ (default-to u0 (map-get? usage-counters tx-sender)) u1)))
    
    ;; Validate usage
    (asserts! (get registered user-account) ERR-NOT-AUTHORIZED)
    (asserts! (>= current-balance credits) ERR-INSUFFICIENT-CREDITS)
    (asserts! (> credits u0) ERR-INVALID-AMOUNT)
    
    ;; Update user account
    (map-set user-accounts tx-sender (merge user-account {
      credit-balance: (- current-balance credits),
      total-consumed: (+ (get total-consumed user-account) credits)
    }))
    
    ;; Record usage history
    (map-set credit-usage { user: tx-sender, usage-id: usage-id } {
      credits-used: credits,
      timestamp: stacks-block-height,
      device-id: device-id,
      usage-type: usage-type
    })
    
    ;; Update usage counter
    (map-set usage-counters tx-sender usage-id)
    
    ;; Emit event
    (emit-credits-consumed tx-sender credits device-id)
    
    (ok true)
  )
)

;; Transfer credits between users
(define-public (transfer-credits (recipient principal) (credits uint))
  (let ((sender-account (unwrap! (get-user-account tx-sender) ERR-USER-NOT-FOUND))
        (recipient-account (unwrap! (get-user-account recipient) ERR-USER-NOT-FOUND))
        (sender-balance (get credit-balance sender-account))
        (recipient-balance (get credit-balance recipient-account)))
    
    ;; Validate transfer
    (asserts! (get registered sender-account) ERR-NOT-AUTHORIZED)
    (asserts! (get registered recipient-account) ERR-INVALID-USER)
    (asserts! (>= sender-balance credits) ERR-INSUFFICIENT-CREDITS)
    (asserts! (> credits u0) ERR-INVALID-AMOUNT)
    
    ;; Update both accounts
    (map-set user-accounts tx-sender (merge sender-account {
      credit-balance: (- sender-balance credits)
    }))
    
    (map-set user-accounts recipient (merge recipient-account {
      credit-balance: (+ recipient-balance credits)
    }))
    
    (print { event: "credits-transferred", from: tx-sender, to: recipient, credits: credits, timestamp: stacks-block-height })
    
    (ok true)
  )
)

;; Administrative functions
(define-public (set-credit-rate (new-rate uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (> new-rate u0) ERR-INVALID-RATE)
    (var-set credit-rate new-rate)
    (ok true)
  )
)

(define-public (set-transaction-fee-rate (new-rate uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (<= new-rate u1000) ERR-INVALID-RATE) ;; Max 10% fee
    (var-set transaction-fee-rate new-rate)
    (ok true)
  )
)

(define-public (set-device-rate (device-id (string-utf8 64)) (credits-per-hour uint) (base-rate uint) (peak-multiplier uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (map-set device-rates device-id {
      credits-per-hour: credits-per-hour,
      base-rate: base-rate,
      peak-multiplier: peak-multiplier
    })
    (ok true)
  )
)

;; Update user device association
(define-public (update-user-device (new-device-id (optional (string-utf8 64))))
  (let ((user-account (unwrap! (get-user-account tx-sender) ERR-USER-NOT-FOUND)))
    (asserts! (get registered user-account) ERR-NOT-AUTHORIZED)
    
    (map-set user-accounts tx-sender (merge user-account {
      device-id: new-device-id
    }))
    
    (ok true)
  )
)

;; Emergency functions
(define-public (emergency-withdraw (amount uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (try! (as-contract (stx-transfer? amount tx-sender CONTRACT-OWNER)))
    (print { event: "emergency-withdrawal", amount: amount, timestamp: stacks-block-height })
    (ok true)
  )
)

;; Get user payment count
(define-read-only (get-user-payment-count (user principal))
  (default-to u0 (map-get? payment-counters user))
)

;; Get user usage count
(define-read-only (get-user-usage-count (user principal))
  (default-to u0 (map-get? usage-counters user))
)

