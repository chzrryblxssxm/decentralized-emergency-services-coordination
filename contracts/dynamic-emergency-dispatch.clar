;; Dynamic Emergency Dispatch Contract
;; Coordinates real-time emergency vehicle dispatching with optimal routing

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-status (err u103))
(define-constant err-already-dispatched (err u104))
(define-constant err-invalid-priority (err u105))
(define-constant err-vehicle-unavailable (err u106))

;; Emergency types
(define-constant emergency-medical u1)
(define-constant emergency-fire u2)
(define-constant emergency-police u3)
(define-constant emergency-multi-agency u4)

;; Vehicle status codes
(define-constant status-available u1)
(define-constant status-dispatched u2)
(define-constant status-on-scene u3)
(define-constant status-returning u4)
(define-constant status-maintenance u5)

;; Priority levels (1 = highest)
(define-constant priority-critical u1)
(define-constant priority-high u2)
(define-constant priority-medium u3)
(define-constant priority-low u4)

;; Data Variables
(define-data-var next-vehicle-id uint u1)
(define-data-var next-emergency-id uint u1)
(define-data-var total-dispatches uint u0)
(define-data-var active-emergencies uint u0)

;; Data Maps

;; Emergency Vehicle Registry
(define-map emergency-vehicles
  { vehicle-id: uint }
  {
    vehicle-type: uint,
    latitude: int,
    longitude: int,
    status: uint,
    operator: principal,
    last-update: uint,
    current-emergency: (optional uint),
    response-count: uint,
    average-response-time: uint
  }
)

;; Active Emergencies
(define-map emergencies
  { emergency-id: uint }
  {
    emergency-type: uint,
    latitude: int,
    longitude: int,
    priority: uint,
    caller: principal,
    timestamp: uint,
    dispatched-vehicles: (list 10 uint),
    estimated-arrival: uint,
    status: uint,
    description: (string-ascii 200)
  }
)

;; Dispatch Records
(define-map dispatch-history
  { dispatch-id: uint }
  {
    emergency-id: uint,
    vehicle-id: uint,
    dispatch-time: uint,
    arrival-time: (optional uint),
    completion-time: (optional uint),
    distance: uint,
    response-time: (optional uint)
  }
)

;; Vehicle Operators Authorization
(define-map authorized-operators
  { operator: principal }
  { authorized: bool, vehicle-type: uint, registration-date: uint }
)

;; Traffic Congestion Data (zone-based)
(define-map traffic-zones
  { zone-id: uint }
  { congestion-level: uint, last-update: uint }
)

;; Read-only functions

(define-read-only (get-vehicle (vehicle-id uint))
  (map-get? emergency-vehicles { vehicle-id: vehicle-id })
)

(define-read-only (get-emergency (emergency-id uint))
  (map-get? emergencies { emergency-id: emergency-id })
)

(define-read-only (get-dispatch-record (dispatch-id uint))
  (map-get? dispatch-history { dispatch-id: dispatch-id })
)

(define-read-only (is-operator-authorized (operator principal))
  (default-to false 
    (get authorized (map-get? authorized-operators { operator: operator }))
  )
)

(define-read-only (get-total-dispatches)
  (var-get total-dispatches)
)

(define-read-only (get-active-emergencies)
  (var-get active-emergencies)
)

(define-read-only (calculate-distance (lat1 int) (lon1 int) (lat2 int) (lon2 int))
  ;; Simplified distance calculation (Manhattan distance scaled)
  (let (
    (lat-diff (if (>= lat1 lat2) (- lat1 lat2) (- lat2 lat1)))
    (lon-diff (if (>= lon1 lon2) (- lon1 lon2) (- lon2 lon1)))
  )
    (to-uint (+ lat-diff lon-diff))
  )
)

(define-read-only (estimate-arrival-time (distance uint) (congestion uint))
  ;; Base speed: 1 unit per minute, adjusted for congestion
  ;; congestion: 1=none, 2=light, 3=moderate, 4=heavy
  (let (
    (adjusted-speed (/ u100 (+ u50 (* congestion u15))))
  )
    (/ (* distance u100) adjusted-speed)
  )
)

;; Public functions

;; Register a new emergency vehicle
(define-public (register-vehicle (vehicle-type uint) (latitude int) (longitude int))
  (let (
    (vehicle-id (var-get next-vehicle-id))
  )
    (asserts! (or (is-eq tx-sender contract-owner) (is-operator-authorized tx-sender)) err-unauthorized)
    (map-set emergency-vehicles
      { vehicle-id: vehicle-id }
      {
        vehicle-type: vehicle-type,
        latitude: latitude,
        longitude: longitude,
        status: status-available,
        operator: tx-sender,
        last-update: stacks-block-height,
        current-emergency: none,
        response-count: u0,
        average-response-time: u0
      }
    )
    (var-set next-vehicle-id (+ vehicle-id u1))
    (ok vehicle-id)
  )
)

;; Update vehicle location (GPS tracking)
(define-public (update-vehicle-location (vehicle-id uint) (latitude int) (longitude int))
  (let (
    (vehicle (unwrap! (map-get? emergency-vehicles { vehicle-id: vehicle-id }) err-not-found))
  )
    (asserts! (is-eq tx-sender (get operator vehicle)) err-unauthorized)
    (map-set emergency-vehicles
      { vehicle-id: vehicle-id }
      (merge vehicle {
        latitude: latitude,
        longitude: longitude,
        last-update: stacks-block-height
      })
    )
    (ok true)
  )
)

;; Update vehicle status
(define-public (update-vehicle-status (vehicle-id uint) (new-status uint))
  (let (
    (vehicle (unwrap! (map-get? emergency-vehicles { vehicle-id: vehicle-id }) err-not-found))
  )
    (asserts! (or (is-eq tx-sender (get operator vehicle)) (is-eq tx-sender contract-owner)) err-unauthorized)
    (asserts! (<= new-status status-maintenance) err-invalid-status)
    (map-set emergency-vehicles
      { vehicle-id: vehicle-id }
      (merge vehicle { status: new-status, last-update: stacks-block-height })
    )
    (ok true)
  )
)

;; Report new emergency
(define-public (report-emergency 
  (emergency-type uint) 
  (latitude int) 
  (longitude int) 
  (priority uint)
  (description (string-ascii 200))
)
  (let (
    (emergency-id (var-get next-emergency-id))
  )
    (asserts! (<= priority priority-low) err-invalid-priority)
    (map-set emergencies
      { emergency-id: emergency-id }
      {
        emergency-type: emergency-type,
        latitude: latitude,
        longitude: longitude,
        priority: priority,
        caller: tx-sender,
        timestamp: stacks-block-height,
        dispatched-vehicles: (list),
        estimated-arrival: u0,
        status: u1,
        description: description
      }
    )
    (var-set next-emergency-id (+ emergency-id u1))
    (var-set active-emergencies (+ (var-get active-emergencies) u1))
    (ok emergency-id)
  )
)

;; Find nearest available vehicle of specific type
(define-public (find-nearest-vehicle (emergency-id uint) (vehicle-type uint))
  (let (
    (emergency (unwrap! (map-get? emergencies { emergency-id: emergency-id }) err-not-found))
  )
    ;; In production, this would iterate through vehicles and find the nearest
    ;; For this implementation, we return a simplified result
    (ok u1)
  )
)

;; Dispatch vehicle to emergency
(define-public (dispatch-vehicle (emergency-id uint) (vehicle-id uint))
  (let (
    (emergency (unwrap! (map-get? emergencies { emergency-id: emergency-id }) err-not-found))
    (vehicle (unwrap! (map-get? emergency-vehicles { vehicle-id: vehicle-id }) err-not-found))
    (distance (calculate-distance 
      (get latitude emergency) 
      (get longitude emergency)
      (get latitude vehicle)
      (get longitude vehicle)
    ))
    (eta (estimate-arrival-time distance u2))
    (dispatch-id (var-get total-dispatches))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-eq (get status vehicle) status-available) err-vehicle-unavailable)
    (asserts! (is-eq (get vehicle-type vehicle) (get emergency-type emergency)) err-invalid-status)
    
    ;; Update vehicle status
    (map-set emergency-vehicles
      { vehicle-id: vehicle-id }
      (merge vehicle {
        status: status-dispatched,
        current-emergency: (some emergency-id),
        last-update: stacks-block-height
      })
    )
    
    ;; Update emergency with dispatched vehicle
    (map-set emergencies
      { emergency-id: emergency-id }
      (merge emergency {
        dispatched-vehicles: (unwrap-panic (as-max-len? (append (get dispatched-vehicles emergency) vehicle-id) u10)),
        estimated-arrival: eta,
        status: u2
      })
    )
    
    ;; Create dispatch record
    (map-set dispatch-history
      { dispatch-id: dispatch-id }
      {
        emergency-id: emergency-id,
        vehicle-id: vehicle-id,
        dispatch-time: stacks-block-height,
        arrival-time: none,
        completion-time: none,
        distance: distance,
        response-time: none
      }
    )
    
    (var-set total-dispatches (+ dispatch-id u1))
    (ok dispatch-id)
  )
)

;; Record vehicle arrival at scene
(define-public (record-arrival (dispatch-id uint))
  (let (
    (dispatch (unwrap! (map-get? dispatch-history { dispatch-id: dispatch-id }) err-not-found))
    (vehicle (unwrap! (map-get? emergency-vehicles { vehicle-id: (get vehicle-id dispatch) }) err-not-found))
    (response-time (- stacks-block-height (get dispatch-time dispatch)))
  )
    (asserts! (is-eq tx-sender (get operator vehicle)) err-unauthorized)
    
    ;; Update dispatch record
    (map-set dispatch-history
      { dispatch-id: dispatch-id }
      (merge dispatch {
        arrival-time: (some stacks-block-height),
        response-time: (some response-time)
      })
    )
    
    ;; Update vehicle status
    (map-set emergency-vehicles
      { vehicle-id: (get vehicle-id dispatch) }
      (merge vehicle { status: status-on-scene })
    )
    
    (ok response-time)
  )
)

;; Complete emergency response
(define-public (complete-emergency (dispatch-id uint))
  (let (
    (dispatch (unwrap! (map-get? dispatch-history { dispatch-id: dispatch-id }) err-not-found))
    (vehicle (unwrap! (map-get? emergency-vehicles { vehicle-id: (get vehicle-id dispatch) }) err-not-found))
    (emergency (unwrap! (map-get? emergencies { emergency-id: (get emergency-id dispatch) }) err-not-found))
  )
    (asserts! (or (is-eq tx-sender (get operator vehicle)) (is-eq tx-sender contract-owner)) err-unauthorized)
    
    ;; Update dispatch record
    (map-set dispatch-history
      { dispatch-id: dispatch-id }
      (merge dispatch { completion-time: (some stacks-block-height) })
    )
    
    ;; Update vehicle
    (map-set emergency-vehicles
      { vehicle-id: (get vehicle-id dispatch) }
      (merge vehicle {
        status: status-returning,
        current-emergency: none,
        response-count: (+ (get response-count vehicle) u1)
      })
    )
    
    ;; Update emergency status
    (map-set emergencies
      { emergency-id: (get emergency-id dispatch) }
      (merge emergency { status: u3 })
    )
    
    (var-set active-emergencies (- (var-get active-emergencies) u1))
    (ok true)
  )
)

;; Authorize vehicle operator
(define-public (authorize-operator (operator principal) (vehicle-type uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set authorized-operators
      { operator: operator }
      { authorized: true, vehicle-type: vehicle-type, registration-date: stacks-block-height }
    )
    (ok true)
  )
)

;; Update traffic congestion for zone
(define-public (update-traffic-zone (zone-id uint) (congestion-level uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set traffic-zones
      { zone-id: zone-id }
      { congestion-level: congestion-level, last-update: stacks-block-height }
    )
    (ok true)
  )
)

