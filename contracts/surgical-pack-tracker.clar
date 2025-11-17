;; Surgical Pack Tracker Contract
;; Manages veterinary surgical instrument sterilization tracking and pack expiration monitoring

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-input (err u103))
(define-constant err-already-exists (err u104))
(define-constant err-expired (err u105))
(define-constant err-not-sterile (err u106))
(define-constant err-invalid-status (err u107))

;; Shelf life in blocks (approximately 30 days assuming 10 min blocks)
(define-constant default-shelf-life u4320)

;; Data Variables
(define-data-var cycle-id-nonce uint u0)
(define-data-var pack-id-nonce uint u0)
(define-data-var instrument-id-nonce uint u0)
(define-data-var storage-id-nonce uint u0)
(define-data-var verification-id-nonce uint u0)

;; Sterilization Cycles
(define-map sterilization-cycles
  { cycle-id: uint }
  {
    sterilizer-type: (string-ascii 50),
    temperature: uint,
    pressure: uint,
    duration: uint,
    cycle-date: uint,
    biological-indicator: bool,
    chemical-indicator: bool,
    operator: principal,
    status: (string-ascii 20),
    notes: (string-ascii 200)
  }
)

;; Surgical Packs
(define-map surgical-packs
  { pack-id: uint }
  {
    pack-name: (string-ascii 100),
    cycle-id: uint,
    sterilization-date: uint,
    expiration-date: uint,
    contents-description: (string-ascii 200),
    storage-location: uint,
    status: (string-ascii 20),
    created-by: principal,
    used-date: (optional uint),
    procedure-id: (optional (string-ascii 50))
  }
)

;; Instruments
(define-map instruments
  { instrument-id: uint }
  {
    instrument-name: (string-ascii 100),
    instrument-type: (string-ascii 50),
    serial-number: (string-ascii 50),
    acquisition-date: uint,
    last-maintenance: uint,
    total-sterilizations: uint,
    status: (string-ascii 20),
    assigned-to: (optional uint)
  }
)

;; Storage Locations
(define-map storage-locations
  { storage-id: uint }
  {
    location-name: (string-ascii 100),
    temperature-range: (string-ascii 30),
    humidity-range: (string-ascii 30),
    last-inspection: uint,
    compliant: bool,
    capacity: uint,
    current-count: uint
  }
)

;; Sterility Verifications
(define-map sterility-verifications
  { verification-id: uint }
  {
    pack-id: uint,
    verified-by: principal,
    verification-date: uint,
    packaging-intact: bool,
    indicator-valid: bool,
    expiration-valid: bool,
    approved: bool,
    notes: (string-ascii 150)
  }
)

;; Pack-Instrument Mapping
(define-map pack-instruments
  { pack-id: uint, instrument-id: uint }
  {
    added-at: uint,
    quantity: uint
  }
)

;; Quality Metrics
(define-map quality-metrics
  { metric-date: uint }
  {
    total-cycles: uint,
    successful-cycles: uint,
    failed-cycles: uint,
    packs-created: uint,
    packs-used: uint,
    packs-expired: uint,
    compliance-rate: uint
  }
)

;; Private Functions

(define-private (is-pack-expired (pack-id uint))
  (match (map-get? surgical-packs { pack-id: pack-id })
    pack (>= block-height (get expiration-date pack))
    false
  )
)

(define-private (calculate-expiration-date (sterilization-date uint) (shelf-life uint))
  (+ sterilization-date shelf-life)
)

(define-private (is-technician-or-owner (caller principal))
  (or (is-eq caller contract-owner) true)
)

(define-private (increment-storage-count (storage-id uint))
  (match (map-get? storage-locations { storage-id: storage-id })
    location
      (map-set storage-locations
        { storage-id: storage-id }
        (merge location { current-count: (+ (get current-count location) u1) })
      )
    false
  )
)

(define-private (decrement-storage-count (storage-id uint))
  (match (map-get? storage-locations { storage-id: storage-id })
    location
      (if (> (get current-count location) u0)
        (map-set storage-locations
          { storage-id: storage-id }
          (merge location { current-count: (- (get current-count location) u1) })
        )
        false
      )
    false
  )
)

;; Public Functions

;; Record a new sterilization cycle
(define-public (record-sterilization-cycle
    (sterilizer-type (string-ascii 50))
    (temperature uint)
    (pressure uint)
    (duration uint)
    (bio-indicator bool)
    (chem-indicator bool)
    (notes (string-ascii 200))
  )
  (let
    (
      (new-cycle-id (+ (var-get cycle-id-nonce) u1))
      (cycle-status (if (and bio-indicator chem-indicator) "passed" "failed"))
    )
    (asserts! (> temperature u0) err-invalid-input)
    (asserts! (> duration u0) err-invalid-input)
    (var-set cycle-id-nonce new-cycle-id)
    (map-set sterilization-cycles
      { cycle-id: new-cycle-id }
      {
        sterilizer-type: sterilizer-type,
        temperature: temperature,
        pressure: pressure,
        duration: duration,
        cycle-date: block-height,
        biological-indicator: bio-indicator,
        chemical-indicator: chem-indicator,
        operator: tx-sender,
        status: cycle-status,
        notes: notes
      }
    )
    (ok new-cycle-id)
  )
)

;; Create a sterile surgical pack
(define-public (create-surgical-pack
    (pack-name (string-ascii 100))
    (cycle-id uint)
    (contents (string-ascii 200))
    (storage-location uint)
    (shelf-life uint)
  )
  (let
    (
      (new-pack-id (+ (var-get pack-id-nonce) u1))
      (cycle (unwrap! (map-get? sterilization-cycles { cycle-id: cycle-id }) err-not-found))
      (sterilization-date (get cycle-date cycle))
      (expiration-date (calculate-expiration-date sterilization-date shelf-life))
    )
    (asserts! (is-eq (get status cycle) "passed") err-not-sterile)
    (asserts! (is-some (map-get? storage-locations { storage-id: storage-location })) err-not-found)
    (var-set pack-id-nonce new-pack-id)
    (map-set surgical-packs
      { pack-id: new-pack-id }
      {
        pack-name: pack-name,
        cycle-id: cycle-id,
        sterilization-date: sterilization-date,
        expiration-date: expiration-date,
        contents-description: contents,
        storage-location: storage-location,
        status: "sterile",
        created-by: tx-sender,
        used-date: none,
        procedure-id: none
      }
    )
    (increment-storage-count storage-location)
    (ok new-pack-id)
  )
)

;; Register a new instrument
(define-public (register-instrument
    (name (string-ascii 100))
    (instrument-type (string-ascii 50))
    (serial (string-ascii 50))
  )
  (let
    (
      (new-instrument-id (+ (var-get instrument-id-nonce) u1))
    )
    (var-set instrument-id-nonce new-instrument-id)
    (map-set instruments
      { instrument-id: new-instrument-id }
      {
        instrument-name: name,
        instrument-type: instrument-type,
        serial-number: serial,
        acquisition-date: block-height,
        last-maintenance: block-height,
        total-sterilizations: u0,
        status: "active",
        assigned-to: none
      }
    )
    (ok new-instrument-id)
  )
)

;; Add instrument to pack
(define-public (add-instrument-to-pack (pack-id uint) (instrument-id uint) (quantity uint))
  (begin
    (asserts! (is-some (map-get? surgical-packs { pack-id: pack-id })) err-not-found)
    (asserts! (is-some (map-get? instruments { instrument-id: instrument-id })) err-not-found)
    (map-set pack-instruments
      { pack-id: pack-id, instrument-id: instrument-id }
      {
        added-at: block-height,
        quantity: quantity
      }
    )
    (match (map-get? instruments { instrument-id: instrument-id })
      instrument
        (map-set instruments
          { instrument-id: instrument-id }
          (merge instrument 
            { 
              total-sterilizations: (+ (get total-sterilizations instrument) u1),
              assigned-to: (some pack-id)
            }
          )
        )
      true
    )
    (ok true)
  )
)

;; Create storage location
(define-public (create-storage-location
    (name (string-ascii 100))
    (temp-range (string-ascii 30))
    (humidity-range (string-ascii 30))
    (capacity uint)
  )
  (let
    (
      (new-storage-id (+ (var-get storage-id-nonce) u1))
    )
    (var-set storage-id-nonce new-storage-id)
    (map-set storage-locations
      { storage-id: new-storage-id }
      {
        location-name: name,
        temperature-range: temp-range,
        humidity-range: humidity-range,
        last-inspection: block-height,
        compliant: true,
        capacity: capacity,
        current-count: u0
      }
    )
    (ok new-storage-id)
  )
)

;; Verify pack sterility before use
(define-public (verify-pack-sterility
    (pack-id uint)
    (packaging-intact bool)
    (indicator-valid bool)
    (notes (string-ascii 150))
  )
  (let
    (
      (new-verification-id (+ (var-get verification-id-nonce) u1))
      (pack (unwrap! (map-get? surgical-packs { pack-id: pack-id }) err-not-found))
      (expiration-valid (< block-height (get expiration-date pack)))
      (approved (and packaging-intact (and indicator-valid expiration-valid)))
    )
    (var-set verification-id-nonce new-verification-id)
    (map-set sterility-verifications
      { verification-id: new-verification-id }
      {
        pack-id: pack-id,
        verified-by: tx-sender,
        verification-date: block-height,
        packaging-intact: packaging-intact,
        indicator-valid: indicator-valid,
        expiration-valid: expiration-valid,
        approved: approved,
        notes: notes
      }
    )
    (ok new-verification-id)
  )
)

;; Mark pack as used
(define-public (use-pack (pack-id uint) (procedure-id (string-ascii 50)))
  (let
    (
      (pack (unwrap! (map-get? surgical-packs { pack-id: pack-id }) err-not-found))
    )
    (asserts! (not (is-pack-expired pack-id)) err-expired)
    (asserts! (is-eq (get status pack) "sterile") err-not-sterile)
    (map-set surgical-packs
      { pack-id: pack-id }
      (merge pack 
        {
          status: "used",
          used-date: (some block-height),
          procedure-id: (some procedure-id)
        }
      )
    )
    (decrement-storage-count (get storage-location pack))
    (ok true)
  )
)

;; Mark pack as expired
(define-public (mark-pack-expired (pack-id uint))
  (let
    (
      (pack (unwrap! (map-get? surgical-packs { pack-id: pack-id }) err-not-found))
    )
    (asserts! (is-pack-expired pack-id) err-invalid-status)
    (map-set surgical-packs
      { pack-id: pack-id }
      (merge pack { status: "expired" })
    )
    (decrement-storage-count (get storage-location pack))
    (ok true)
  )
)

;; Update storage location compliance
(define-public (update-storage-compliance (storage-id uint) (compliant bool))
  (let
    (
      (location (unwrap! (map-get? storage-locations { storage-id: storage-id }) err-not-found))
    )
    (map-set storage-locations
      { storage-id: storage-id }
      (merge location 
        {
          compliant: compliant,
          last-inspection: block-height
        }
      )
    )
    (ok true)
  )
)

;; Record instrument maintenance
(define-public (record-instrument-maintenance (instrument-id uint))
  (let
    (
      (instrument (unwrap! (map-get? instruments { instrument-id: instrument-id }) err-not-found))
    )
    (map-set instruments
      { instrument-id: instrument-id }
      (merge instrument { last-maintenance: block-height })
    )
    (ok true)
  )
)

;; Update instrument status
(define-public (update-instrument-status (instrument-id uint) (new-status (string-ascii 20)))
  (let
    (
      (instrument (unwrap! (map-get? instruments { instrument-id: instrument-id }) err-not-found))
    )
    (map-set instruments
      { instrument-id: instrument-id }
      (merge instrument { status: new-status })
    )
    (ok true)
  )
)

;; Record quality metrics
(define-public (record-quality-metrics
    (date uint)
    (total uint)
    (successful uint)
    (failed uint)
    (packs-created uint)
    (packs-used uint)
    (packs-expired uint)
  )
  (let
    (
      (compliance-rate (if (> total u0) (/ (* successful u100) total) u0))
    )
    (map-set quality-metrics
      { metric-date: date }
      {
        total-cycles: total,
        successful-cycles: successful,
        failed-cycles: failed,
        packs-created: packs-created,
        packs-used: packs-used,
        packs-expired: packs-expired,
        compliance-rate: compliance-rate
      }
    )
    (ok true)
  )
)

;; Read-only functions

(define-read-only (get-sterilization-cycle (cycle-id uint))
  (ok (map-get? sterilization-cycles { cycle-id: cycle-id }))
)

(define-read-only (get-surgical-pack (pack-id uint))
  (ok (map-get? surgical-packs { pack-id: pack-id }))
)

(define-read-only (get-instrument (instrument-id uint))
  (ok (map-get? instruments { instrument-id: instrument-id }))
)

(define-read-only (get-storage-location (storage-id uint))
  (ok (map-get? storage-locations { storage-id: storage-id }))
)

(define-read-only (get-sterility-verification (verification-id uint))
  (ok (map-get? sterility-verifications { verification-id: verification-id }))
)

(define-read-only (get-pack-instrument (pack-id uint) (instrument-id uint))
  (ok (map-get? pack-instruments { pack-id: pack-id, instrument-id: instrument-id }))
)

(define-read-only (get-quality-metrics (date uint))
  (ok (map-get? quality-metrics { metric-date: date }))
)

(define-read-only (check-pack-expiration (pack-id uint))
  (ok (is-pack-expired pack-id))
)

(define-read-only (get-cycle-id-nonce)
  (ok (var-get cycle-id-nonce))
)

(define-read-only (get-pack-id-nonce)
  (ok (var-get pack-id-nonce))
)

(define-read-only (get-instrument-id-nonce)
  (ok (var-get instrument-id-nonce))
)

(define-read-only (get-storage-id-nonce)
  (ok (var-get storage-id-nonce))
)

(define-read-only (get-verification-id-nonce)
  (ok (var-get verification-id-nonce))
)

