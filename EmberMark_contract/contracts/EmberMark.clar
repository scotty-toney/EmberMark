;; EmberMark - Product-Level Carbon Footprint Verification
;;
;; Immutable emissions data registry for products so greenwashing has nowhere to hide.
;; Manufacturers register products, accredited verifiers submit lifecycle emissions
;; records, and anyone can audit the chain of custody on-chain.
;;
;; Roles
;;   contract-owner  : deploys contract, manages verifiers and admins
;;   admin           : can register products on behalf of manufacturers
;;   verifier        : accredited third-party that submits emissions records
;;   manufacturer    : principal that owns a product entry
;;   public          : read-only access to all data

;; ---------------------------------------------------------------------------
;; Constants
;; ---------------------------------------------------------------------------

(define-constant CONTRACT-OWNER tx-sender)

(define-constant ERR-NOT-OWNER             (err u100))
(define-constant ERR-NOT-ADMIN             (err u101))
(define-constant ERR-NOT-VERIFIER          (err u102))
(define-constant ERR-NOT-AUTHORIZED        (err u103))
(define-constant ERR-PRODUCT-NOT-FOUND     (err u104))
(define-constant ERR-PRODUCT-EXISTS        (err u105))
(define-constant ERR-RECORD-NOT-FOUND      (err u106))
(define-constant ERR-VERIFIER-NOT-FOUND    (err u107))
(define-constant ERR-VERIFIER-EXISTS       (err u108))
(define-constant ERR-ADMIN-EXISTS          (err u109))
(define-constant ERR-ADMIN-NOT-FOUND       (err u110))
(define-constant ERR-PRODUCT-RETIRED       (err u111))
(define-constant ERR-INVALID-SCOPE        (err u112))
(define-constant ERR-INVALID-UNIT         (err u113))
(define-constant ERR-ZERO-EMISSIONS       (err u114))
(define-constant ERR-EMPTY-STRING         (err u115))
(define-constant ERR-RECORD-DISPUTED      (err u116))
(define-constant ERR-ALREADY-VERIFIED     (err u117))
(define-constant ERR-RECORD-NOT-PENDING   (err u118))
(define-constant ERR-SELF-VERIFY          (err u119))

;; Emission scope codes (GHG Protocol scopes 1, 2, 3)
(define-constant SCOPE-1 u1)   ;; direct emissions
(define-constant SCOPE-2 u2)   ;; indirect - purchased energy
(define-constant SCOPE-3 u3)   ;; value chain emissions (lifecycle)

;; Record status codes
(define-constant STATUS-PENDING   u0)
(define-constant STATUS-VERIFIED  u1)
(define-constant STATUS-DISPUTED  u2)
(define-constant STATUS-RETRACTED u3)

;; ---------------------------------------------------------------------------
;; Data Variables
;; ---------------------------------------------------------------------------

(define-data-var product-nonce uint u0)
(define-data-var record-nonce  uint u0)

;; ---------------------------------------------------------------------------
;; Data Maps
;; ---------------------------------------------------------------------------

;; Admins
(define-map admins
  { admin: principal }
  { added-at: uint, added-by: principal }
)

;; Accredited verifiers
(define-map verifiers
  { verifier: principal }
  {
    name:          (string-ascii 64),
    accreditation: (string-ascii 64),   ;; e.g. "ISO 14064", "Gold Standard"
    active:        bool,
    added-at:      uint,
    added-by:      principal,
    record-count:  uint
  }
)

;; Products registered in the registry
(define-map products
  { product-id: uint }
  {
    name:          (string-ascii 128),
    sku:           (string-ascii 64),
    category:      (string-ascii 64),
    manufacturer:  principal,
    registered-by: principal,
    registered-at: uint,
    retired:       bool,
    retired-at:    uint,
    record-count:  uint,
    latest-record: uint            ;; record-id of most recent verified record, 0 = none
  }
)

;; Per-manufacturer product count for enumeration
(define-map manufacturer-product-count
  { manufacturer: principal }
  { count: uint }
)

;; Emissions records - IMMUTABLE once written (no update path for core fields)
(define-map emissions-records
  { record-id: uint }
  {
    product-id:       uint,
    scope:            uint,          ;; 1, 2, or 3
    co2e-kg:          uint,          ;; kg CO2-equivalent x 1000 (3 decimal places implied)
    unit-description: (string-ascii 64),  ;; e.g. "per unit", "per kg", "per litre"
    methodology:      (string-ascii 128), ;; e.g. "ISO 14040 LCA"
    evidence-hash:    (buff 32),     ;; SHA-256 of off-chain evidence document
    submitted-by:     principal,
    submitted-at:     uint,
    status:           uint,
    verified-by:      (optional principal),
    verified-at:      uint,
    dispute-reason:   (string-ascii 256),
    retract-reason:   (string-ascii 256)
  }
)

;; Record index per product (product-id + index -> record-id)
(define-map product-records
  { product-id: uint, index: uint }
  { record-id: uint }
)

;; ---------------------------------------------------------------------------
;; Private helpers
;; ---------------------------------------------------------------------------

(define-private (is-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-admin)
  (or
    (is-owner)
    (is-some (map-get? admins { admin: tx-sender }))
  )
)

(define-private (is-active-verifier (who principal))
  (match (map-get? verifiers { verifier: who })
    v (get active v)
    false
  )
)

(define-private (valid-scope (scope uint))
  (or (is-eq scope SCOPE-1)
      (or (is-eq scope SCOPE-2) (is-eq scope SCOPE-3)))
)

(define-private (increment-product-nonce)
  (let ((next (+ (var-get product-nonce) u1)))
    (var-set product-nonce next)
    next
  )
)

(define-private (increment-record-nonce)
  (let ((next (+ (var-get record-nonce) u1)))
    (var-set record-nonce next)
    next
  )
)

;; ---------------------------------------------------------------------------
;; Admin management (owner only)
;; ---------------------------------------------------------------------------

(define-public (add-admin (new-admin principal))
  (begin
    (asserts! (is-owner) ERR-NOT-OWNER)
    (asserts! (is-none (map-get? admins { admin: new-admin })) ERR-ADMIN-EXISTS)
    (map-set admins
      { admin: new-admin }
      { added-at: stacks-block-height, added-by: tx-sender }
    )
    (ok true)
  )
)

(define-public (remove-admin (old-admin principal))
  (begin
    (asserts! (is-owner) ERR-NOT-OWNER)
    (asserts! (is-some (map-get? admins { admin: old-admin })) ERR-ADMIN-NOT-FOUND)
    (map-delete admins { admin: old-admin })
    (ok true)
  )
)

;; ---------------------------------------------------------------------------
;; Verifier management (owner or admin)
;; ---------------------------------------------------------------------------

(define-public (register-verifier
    (verifier-principal principal)
    (name              (string-ascii 64))
    (accreditation     (string-ascii 64))
  )
  (begin
    (asserts! (is-admin) ERR-NOT-ADMIN)
    (asserts! (is-none (map-get? verifiers { verifier: verifier-principal })) ERR-VERIFIER-EXISTS)
    (asserts! (> (len name) u0) ERR-EMPTY-STRING)
    (asserts! (> (len accreditation) u0) ERR-EMPTY-STRING)
    (map-set verifiers
      { verifier: verifier-principal }
      {
        name:          name,
        accreditation: accreditation,
        active:        true,
        added-at:      stacks-block-height,
        added-by:      tx-sender,
        record-count:  u0
      }
    )
    (ok true)
  )
)

(define-public (deactivate-verifier (verifier-principal principal))
  (let ((v (unwrap! (map-get? verifiers { verifier: verifier-principal }) ERR-VERIFIER-NOT-FOUND)))
    (asserts! (is-admin) ERR-NOT-ADMIN)
    (map-set verifiers
      { verifier: verifier-principal }
      (merge v { active: false })
    )
    (ok true)
  )
)

(define-public (reactivate-verifier (verifier-principal principal))
  (let ((v (unwrap! (map-get? verifiers { verifier: verifier-principal }) ERR-VERIFIER-NOT-FOUND)))
    (asserts! (is-admin) ERR-NOT-ADMIN)
    (map-set verifiers
      { verifier: verifier-principal }
      (merge v { active: true })
    )
    (ok true)
  )
)

;; ---------------------------------------------------------------------------
;; Product registration
;; ---------------------------------------------------------------------------

;; Admin registers a product on behalf of a manufacturer
(define-public (register-product
    (name         (string-ascii 128))
    (sku          (string-ascii 64))
    (category     (string-ascii 64))
    (manufacturer principal)
  )
  (let ((product-id (increment-product-nonce)))
    (asserts! (is-admin) ERR-NOT-ADMIN)
    (asserts! (> (len name) u0) ERR-EMPTY-STRING)
    (asserts! (> (len sku)  u0) ERR-EMPTY-STRING)
    (map-set products
      { product-id: product-id }
      {
        name:          name,
        sku:           sku,
        category:      category,
        manufacturer:  manufacturer,
        registered-by: tx-sender,
        registered-at: stacks-block-height,
        retired:       false,
        retired-at:    u0,
        record-count:  u0,
        latest-record: u0
      }
    )
    (let ((mfr-count (default-to { count: u0 }
                        (map-get? manufacturer-product-count { manufacturer: manufacturer }))))
      (map-set manufacturer-product-count
        { manufacturer: manufacturer }
        { count: (+ (get count mfr-count) u1) }
      )
    )
    (ok product-id)
  )
)

;; Manufacturer self-registers their own product
(define-public (self-register-product
    (name     (string-ascii 128))
    (sku      (string-ascii 64))
    (category (string-ascii 64))
  )
  (let ((product-id (increment-product-nonce)))
    (asserts! (> (len name) u0) ERR-EMPTY-STRING)
    (asserts! (> (len sku)  u0) ERR-EMPTY-STRING)
    (map-set products
      { product-id: product-id }
      {
        name:          name,
        sku:           sku,
        category:      category,
        manufacturer:  tx-sender,
        registered-by: tx-sender,
        registered-at: stacks-block-height,
        retired:       false,
        retired-at:    u0,
        record-count:  u0,
        latest-record: u0
      }
    )
    (let ((mfr-count (default-to { count: u0 }
                        (map-get? manufacturer-product-count { manufacturer: tx-sender }))))
      (map-set manufacturer-product-count
        { manufacturer: tx-sender }
        { count: (+ (get count mfr-count) u1) }
      )
    )
    (ok product-id)
  )
)

;; Retire a product (admin or the owning manufacturer)
(define-public (retire-product (product-id uint))
  (let ((p (unwrap! (map-get? products { product-id: product-id }) ERR-PRODUCT-NOT-FOUND)))
    (asserts! (or (is-admin) (is-eq tx-sender (get manufacturer p))) ERR-NOT-AUTHORIZED)
    (asserts! (not (get retired p)) ERR-PRODUCT-RETIRED)
    (map-set products
      { product-id: product-id }
      (merge p { retired: true, retired-at: stacks-block-height })
    )
    (ok true)
  )
)

;; ---------------------------------------------------------------------------
;; Emissions record submission (active verifiers only)
;; ---------------------------------------------------------------------------

;; Submit an emissions record for a product.
;; co2e-kg is stored as an integer with 3 implied decimal places.
;; Example: u12345 represents 12.345 kg CO2e per unit.
(define-public (submit-emissions-record
    (product-id       uint)
    (scope            uint)
    (co2e-kg          uint)
    (unit-description (string-ascii 64))
    (methodology      (string-ascii 128))
    (evidence-hash    (buff 32))
  )
  (let (
    (p         (unwrap! (map-get? products { product-id: product-id }) ERR-PRODUCT-NOT-FOUND))
    (record-id (increment-record-nonce))
  )
    (asserts! (is-active-verifier tx-sender) ERR-NOT-VERIFIER)
    (asserts! (not (get retired p)) ERR-PRODUCT-RETIRED)
    (asserts! (valid-scope scope) ERR-INVALID-SCOPE)
    (asserts! (> co2e-kg u0) ERR-ZERO-EMISSIONS)
    (asserts! (> (len unit-description) u0) ERR-INVALID-UNIT)
    (asserts! (> (len methodology) u0) ERR-EMPTY-STRING)

    ;; Write the immutable emissions record
    (map-set emissions-records
      { record-id: record-id }
      {
        product-id:       product-id,
        scope:            scope,
        co2e-kg:          co2e-kg,
        unit-description: unit-description,
        methodology:      methodology,
        evidence-hash:    evidence-hash,
        submitted-by:     tx-sender,
        submitted-at:     stacks-block-height,
        status:           STATUS-PENDING,
        verified-by:      none,
        verified-at:      u0,
        dispute-reason:   "",
        retract-reason:   ""
      }
    )

    ;; Index the record under the product
    (map-set product-records
      { product-id: product-id, index: (get record-count p) }
      { record-id: record-id }
    )

    ;; Increment product record count
    (map-set products
      { product-id: product-id }
      (merge p { record-count: (+ (get record-count p) u1) })
    )

    ;; Increment verifier record count
    (let ((v (unwrap! (map-get? verifiers { verifier: tx-sender }) ERR-VERIFIER-NOT-FOUND)))
      (map-set verifiers
        { verifier: tx-sender }
        (merge v { record-count: (+ (get record-count v) u1) })
      )
    )

    (ok record-id)
  )
)

;; ---------------------------------------------------------------------------
;; Record verification workflow
;; ---------------------------------------------------------------------------

;; A second active verifier independently confirms the record is accurate.
;; The verifier who submitted the record cannot self-verify.
(define-public (verify-record (record-id uint))
  (let ((r (unwrap! (map-get? emissions-records { record-id: record-id }) ERR-RECORD-NOT-FOUND)))
    (asserts! (is-active-verifier tx-sender) ERR-NOT-VERIFIER)
    (asserts! (not (is-eq tx-sender (get submitted-by r))) ERR-SELF-VERIFY)
    (asserts! (is-eq (get status r) STATUS-PENDING) ERR-RECORD-NOT-PENDING)
    (let ((p (unwrap! (map-get? products { product-id: (get product-id r) }) ERR-PRODUCT-NOT-FOUND)))
      (map-set emissions-records
        { record-id: record-id }
        (merge r {
          status:      STATUS-VERIFIED,
          verified-by: (some tx-sender),
          verified-at: stacks-block-height
        })
      )
      ;; Update the product to point to this latest verified record
      (map-set products
        { product-id: (get product-id r) }
        (merge p { latest-record: record-id })
      )
    )
    (ok true)
  )
)

;; Raise a dispute against a pending or verified record.
;; Only active verifiers or admins may dispute.
(define-public (dispute-record (record-id uint) (reason (string-ascii 256)))
  (let ((r (unwrap! (map-get? emissions-records { record-id: record-id }) ERR-RECORD-NOT-FOUND)))
    (asserts! (or (is-admin) (is-active-verifier tx-sender)) ERR-NOT-AUTHORIZED)
    (asserts! (> (len reason) u0) ERR-EMPTY-STRING)
    (asserts! (or (is-eq (get status r) STATUS-PENDING)
                  (is-eq (get status r) STATUS-VERIFIED))
              ERR-RECORD-DISPUTED)
    (map-set emissions-records
      { record-id: record-id }
      (merge r { status: STATUS-DISPUTED, dispute-reason: reason })
    )
    (ok true)
  )
)

;; Resolve a dispute back to verified (admin only, after independent investigation)
(define-public (resolve-dispute (record-id uint))
  (let ((r (unwrap! (map-get? emissions-records { record-id: record-id }) ERR-RECORD-NOT-FOUND)))
    (asserts! (is-admin) ERR-NOT-ADMIN)
    (asserts! (is-eq (get status r) STATUS-DISPUTED) ERR-RECORD-NOT-PENDING)
    (let ((p (unwrap! (map-get? products { product-id: (get product-id r) }) ERR-PRODUCT-NOT-FOUND)))
      (map-set emissions-records
        { record-id: record-id }
        (merge r {
          status:         STATUS-VERIFIED,
          dispute-reason: ""
        })
      )
      (map-set products
        { product-id: (get product-id r) }
        (merge p { latest-record: record-id })
      )
    )
    (ok true)
  )
)

;; The original submitting verifier or an admin may retract a record permanently.
;; The retraction reason is stored immutably alongside the record.
(define-public (retract-record (record-id uint) (reason (string-ascii 256)))
  (let ((r (unwrap! (map-get? emissions-records { record-id: record-id }) ERR-RECORD-NOT-FOUND)))
    (asserts! (or (is-admin) (is-eq tx-sender (get submitted-by r))) ERR-NOT-AUTHORIZED)
    (asserts! (not (is-eq (get status r) STATUS-RETRACTED)) ERR-RECORD-NOT-PENDING)
    (asserts! (> (len reason) u0) ERR-EMPTY-STRING)
    (map-set emissions-records
      { record-id: record-id }
      (merge r { status: STATUS-RETRACTED, retract-reason: reason })
    )
    (ok true)
  )
)

;; ---------------------------------------------------------------------------
;; Read-only queries
;; ---------------------------------------------------------------------------

(define-read-only (get-product (product-id uint))
  (map-get? products { product-id: product-id })
)

(define-read-only (get-emissions-record (record-id uint))
  (map-get? emissions-records { record-id: record-id })
)

(define-read-only (get-product-record-id (product-id uint) (index uint))
  (map-get? product-records { product-id: product-id, index: index })
)

(define-read-only (get-verifier-info (verifier-principal principal))
  (map-get? verifiers { verifier: verifier-principal })
)

(define-read-only (get-admin-info (admin-principal principal))
  (map-get? admins { admin: admin-principal })
)

(define-read-only (get-manufacturer-product-count (manufacturer principal))
  (default-to u0
    (get count (map-get? manufacturer-product-count { manufacturer: manufacturer })))
)

(define-read-only (get-total-products)
  (var-get product-nonce)
)

(define-read-only (get-total-records)
  (var-get record-nonce)
)

;; Returns the latest verified emissions record for a product (if any)
(define-read-only (get-latest-verified-record (product-id uint))
  (match (map-get? products { product-id: product-id })
    p (let ((latest-id (get latest-record p)))
        (if (is-eq latest-id u0)
          none
          (map-get? emissions-records { record-id: latest-id })
        )
      )
    none
  )
)

;; Returns the summarised carbon label for a product based on its latest verified record.
;; co2e-kg uses 3 implied decimal places (e.g. u12345 = 12.345 kg CO2e per unit).
(define-read-only (get-carbon-label (product-id uint))
  (match (get-latest-verified-record product-id)
    r (some {
        co2e-kg:          (get co2e-kg r),
        scope:            (get scope r),
        unit-description: (get unit-description r),
        methodology:      (get methodology r),
        verified-by:      (get verified-by r),
        verified-at:      (get verified-at r)
      })
    none
  )
)

;; Check whether a principal is a currently active verifier
(define-read-only (check-verifier (who principal))
  (is-active-verifier who)
)

;; Check whether a principal is an admin (includes the contract owner)
(define-read-only (check-admin (who principal))
  (or
    (is-eq who CONTRACT-OWNER)
    (is-some (map-get? admins { admin: who }))
  )
)

;; Return the contract owner principal
(define-read-only (get-contract-owner)
  CONTRACT-OWNER
)
