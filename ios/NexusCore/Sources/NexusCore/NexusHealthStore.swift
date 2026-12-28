import Foundation
#if os(iOS) && canImport(HealthKit)
import HealthKit
import UIKit

private extension NexusHealthMetric {
    var sampleType: HKSampleType? {
        switch self {
        case .dietaryCalcium: return HKObjectType.quantityType(forIdentifier: .dietaryCalcium)
        case .dietaryChloride: return HKObjectType.quantityType(forIdentifier: .dietaryChloride)
        case .dietaryCholesterol: return HKObjectType.quantityType(forIdentifier: .dietaryCholesterol)
        case .dietaryCopper: return HKObjectType.quantityType(forIdentifier: .dietaryCopper)
        case .dietaryIron: return HKObjectType.quantityType(forIdentifier: .dietaryIron)
        case .dietaryMagnesium: return HKObjectType.quantityType(forIdentifier: .dietaryMagnesium)
        case .dietaryManganese: return HKObjectType.quantityType(forIdentifier: .dietaryManganese)
        case .dietaryNiacin: return HKObjectType.quantityType(forIdentifier: .dietaryNiacin)
        case .dietaryPantothenicAcid: return HKObjectType.quantityType(forIdentifier: .dietaryPantothenicAcid)
        case .dietaryPhosphorus: return HKObjectType.quantityType(forIdentifier: .dietaryPhosphorus)
        case .dietaryPotassium: return HKObjectType.quantityType(forIdentifier: .dietaryPotassium)
        case .dietaryRiboflavin: return HKObjectType.quantityType(forIdentifier: .dietaryRiboflavin)
        case .dietaryThiamin: return HKObjectType.quantityType(forIdentifier: .dietaryThiamin)
        case .dietaryVitaminB6: return HKObjectType.quantityType(forIdentifier: .dietaryVitaminB6)
        case .dietaryVitaminC: return HKObjectType.quantityType(forIdentifier: .dietaryVitaminC)
        case .dietaryVitaminE: return HKObjectType.quantityType(forIdentifier: .dietaryVitaminE)
        case .dietaryZinc: return HKObjectType.quantityType(forIdentifier: .dietaryZinc)
        case .dietaryBiotin: return HKObjectType.quantityType(forIdentifier: .dietaryBiotin)
        case .dietaryChromium: return HKObjectType.quantityType(forIdentifier: .dietaryChromium)
        case .dietaryFolate: return HKObjectType.quantityType(forIdentifier: .dietaryFolate)
        case .dietaryIodine: return HKObjectType.quantityType(forIdentifier: .dietaryIodine)
        case .dietaryMolybdenum: return HKObjectType.quantityType(forIdentifier: .dietaryMolybdenum)
        case .dietarySelenium: return HKObjectType.quantityType(forIdentifier: .dietarySelenium)
        case .dietaryVitaminA: return HKObjectType.quantityType(forIdentifier: .dietaryVitaminA)
        case .dietaryVitaminB12: return HKObjectType.quantityType(forIdentifier: .dietaryVitaminB12)
        case .dietaryVitaminD: return HKObjectType.quantityType(forIdentifier: .dietaryVitaminD)
        case .dietaryVitaminK: return HKObjectType.quantityType(forIdentifier: .dietaryVitaminK)
        case .dietaryFatMonounsaturated: return HKObjectType.quantityType(forIdentifier: .dietaryFatMonounsaturated)
        case .dietaryFatPolyunsaturated: return HKObjectType.quantityType(forIdentifier: .dietaryFatPolyunsaturated)
        case .dietaryFatSaturated: return HKObjectType.quantityType(forIdentifier: .dietaryFatSaturated)
        case .dietarySugar: return HKObjectType.quantityType(forIdentifier: .dietarySugar)
        case .distanceDownhillSnowSports: return HKObjectType.quantityType(forIdentifier: .distanceDownhillSnowSports)
        case .distanceCrossCountrySkiing: return HKObjectType.quantityType(forIdentifier: .distanceCrossCountrySkiing)
        case .distancePaddleSports: return HKObjectType.quantityType(forIdentifier: .distancePaddleSports)
        case .distanceRowing: return HKObjectType.quantityType(forIdentifier: .distanceRowing)
        case .distanceSkatingSports: return HKObjectType.quantityType(forIdentifier: .distanceSkatingSports)
        case .runningSpeed: return HKObjectType.quantityType(forIdentifier: .runningSpeed)
        case .runningGroundContactTime: return HKObjectType.quantityType(forIdentifier: .runningGroundContactTime)
        case .runningVerticalOscillation: return HKObjectType.quantityType(forIdentifier: .runningVerticalOscillation)
        case .cyclingSpeed: return HKObjectType.quantityType(forIdentifier: .cyclingSpeed)
        case .cyclingCadence: return HKObjectType.quantityType(forIdentifier: .cyclingCadence)
        case .cyclingFunctionalThresholdPower: return HKObjectType.quantityType(forIdentifier: .cyclingFunctionalThresholdPower)
        case .rowingSpeed: return HKObjectType.quantityType(forIdentifier: .rowingSpeed)
        case .crossCountrySkiingSpeed: return HKObjectType.quantityType(forIdentifier: .crossCountrySkiingSpeed)
        case .paddleSportsSpeed: return HKObjectType.quantityType(forIdentifier: .paddleSportsSpeed)
        case .appleMoveTime: return HKObjectType.quantityType(forIdentifier: .appleMoveTime)
        case .numberOfTimesFallen: return HKObjectType.quantityType(forIdentifier: .numberOfTimesFallen)
        case .inhalerUsage: return HKObjectType.quantityType(forIdentifier: .inhalerUsage)
        case .forcedExpiratoryVolume1: return HKObjectType.quantityType(forIdentifier: .forcedExpiratoryVolume1)
        case .forcedVitalCapacity: return HKObjectType.quantityType(forIdentifier: .forcedVitalCapacity)
        case .peakExpiratoryFlowRate: return HKObjectType.quantityType(forIdentifier: .peakExpiratoryFlowRate)
        case .basalBodyTemperature: return HKObjectType.quantityType(forIdentifier: .basalBodyTemperature)
        case .atrialFibrillationBurden: return HKObjectType.quantityType(forIdentifier: .atrialFibrillationBurden)
        case .lowHeartRateEvent: return HKObjectType.categoryType(forIdentifier: .lowHeartRateEvent)
        case .highHeartRateEvent: return HKObjectType.categoryType(forIdentifier: .highHeartRateEvent)
        case .irregularHeartRhythmEvent: return HKObjectType.categoryType(forIdentifier: .irregularHeartRhythmEvent)
        case .lowCardioFitnessEvent: return HKObjectType.categoryType(forIdentifier: .lowCardioFitnessEvent)
        case .environmentalAudioExposureEvent: return HKObjectType.categoryType(forIdentifier: .environmentalAudioExposureEvent)
        case .headphoneAudioExposureEvent: return HKObjectType.categoryType(forIdentifier: .headphoneAudioExposureEvent)
        case .appleWalkingSteadinessEvent: return HKObjectType.categoryType(forIdentifier: .appleWalkingSteadinessEvent)
        case .intermenstrualBleeding: return HKObjectType.categoryType(forIdentifier: .intermenstrualBleeding)
        case .infrequentMenstrualCycles: return HKObjectType.categoryType(forIdentifier: .infrequentMenstrualCycles)
        case .irregularMenstrualCycles: return HKObjectType.categoryType(forIdentifier: .irregularMenstrualCycles)
        case .prolongedMenstrualPeriods: return HKObjectType.categoryType(forIdentifier: .prolongedMenstrualPeriods)
        case .pregnancy: return HKObjectType.categoryType(forIdentifier: .pregnancy)
        case .lactation: return HKObjectType.categoryType(forIdentifier: .lactation)
        case .ecg: return HKObjectType.electrocardiogramType()
        case .audiogram: return HKObjectType.audiogramSampleType()
        case .sleep: return HKObjectType.categoryType(forIdentifier: .sleepAnalysis)
        case .heartRate: return HKObjectType.quantityType(forIdentifier: .heartRate)
        case .restingHeartRate: return HKObjectType.quantityType(forIdentifier: .restingHeartRate)
        case .hrv: return HKObjectType.quantityType(forIdentifier: .heartRateVariabilitySDNN)
        case .walkingHR: return HKObjectType.quantityType(forIdentifier: .walkingHeartRateAverage)
        case .recoveryHR: return HKObjectType.quantityType(forIdentifier: .heartRateRecoveryOneMinute)
        case .steps: return HKObjectType.quantityType(forIdentifier: .stepCount)
        case .activeEnergy: return HKObjectType.quantityType(forIdentifier: .activeEnergyBurned)
        case .basalEnergy: return HKObjectType.quantityType(forIdentifier: .basalEnergyBurned)
        case .exercise: return HKObjectType.quantityType(forIdentifier: .appleExerciseTime)
        case .standTime: return HKObjectType.quantityType(forIdentifier: .appleStandTime)
        case .floors: return HKObjectType.quantityType(forIdentifier: .flightsClimbed)
        case .walkingDistance: return HKObjectType.quantityType(forIdentifier: .distanceWalkingRunning)
        case .cyclingDistance: return HKObjectType.quantityType(forIdentifier: .distanceCycling)
        case .swimDistance: return HKObjectType.quantityType(forIdentifier: .distanceSwimming)
        case .wheelDistance: return HKObjectType.quantityType(forIdentifier: .distanceWheelchair)
        case .wheelPush: return HKObjectType.quantityType(forIdentifier: .pushCount)
        case .workouts: return HKObjectType.workoutType()
        case .weight: return HKObjectType.quantityType(forIdentifier: .bodyMass)
        case .height: return HKObjectType.quantityType(forIdentifier: .height)
        case .bodyFat: return HKObjectType.quantityType(forIdentifier: .bodyFatPercentage)
        case .leanMass: return HKObjectType.quantityType(forIdentifier: .leanBodyMass)
        case .bmi: return HKObjectType.quantityType(forIdentifier: .bodyMassIndex)
        case .waist: return HKObjectType.quantityType(forIdentifier: .waistCircumference)
        case .respiration: return HKObjectType.quantityType(forIdentifier: .respiratoryRate)
        case .oxygen: return HKObjectType.quantityType(forIdentifier: .oxygenSaturation)
        case .temperature: return HKObjectType.quantityType(forIdentifier: .bodyTemperature)
        case .wristTemp: return HKObjectType.quantityType(forIdentifier: .appleSleepingWristTemperature)
        case .systolic: return HKObjectType.quantityType(forIdentifier: .bloodPressureSystolic)
        case .diastolic: return HKObjectType.quantityType(forIdentifier: .bloodPressureDiastolic)
        case .glucose: return HKObjectType.quantityType(forIdentifier: .bloodGlucose)
        case .walkingSpeed: return HKObjectType.quantityType(forIdentifier: .walkingSpeed)
        case .walkingStep: return HKObjectType.quantityType(forIdentifier: .walkingStepLength)
        case .walkingAsymmetry: return HKObjectType.quantityType(forIdentifier: .walkingAsymmetryPercentage)
        case .doubleSupport: return HKObjectType.quantityType(forIdentifier: .walkingDoubleSupportPercentage)
        case .sixMinute: return HKObjectType.quantityType(forIdentifier: .sixMinuteWalkTestDistance)
        case .vo2: return HKObjectType.quantityType(forIdentifier: .vo2Max)
        case .dietEnergy: return HKObjectType.quantityType(forIdentifier: .dietaryEnergyConsumed)
        case .water: return HKObjectType.quantityType(forIdentifier: .dietaryWater)
        case .protein: return HKObjectType.quantityType(forIdentifier: .dietaryProtein)
        case .carbs: return HKObjectType.quantityType(forIdentifier: .dietaryCarbohydrates)
        case .fat: return HKObjectType.quantityType(forIdentifier: .dietaryFatTotal)
        case .fiber: return HKObjectType.quantityType(forIdentifier: .dietaryFiber)
        case .caffeine: return HKObjectType.quantityType(forIdentifier: .dietaryCaffeine)
        case .sodium: return HKObjectType.quantityType(forIdentifier: .dietarySodium)
        case .mindful: return HKObjectType.categoryType(forIdentifier: .mindfulSession)
        case .daylight: return HKObjectType.quantityType(forIdentifier: .timeInDaylight)
        case .strokes: return HKObjectType.quantityType(forIdentifier: .swimmingStrokeCount)
        case .runningPower: return HKObjectType.quantityType(forIdentifier: .runningPower)
        case .runningStride: return HKObjectType.quantityType(forIdentifier: .runningStrideLength)
        case .cyclingPower: return HKObjectType.quantityType(forIdentifier: .cyclingPower)
        case .waterTemp: return HKObjectType.quantityType(forIdentifier: .waterTemperature)
        case .audioEnv: return HKObjectType.quantityType(forIdentifier: .environmentalAudioExposure)
        case .audioHead: return HKObjectType.quantityType(forIdentifier: .headphoneAudioExposure)
        case .menstrual: return HKObjectType.categoryType(forIdentifier: .menstrualFlow)
        case .headache: return HKObjectType.categoryType(forIdentifier: .headache)
        case .fatigue: return HKObjectType.categoryType(forIdentifier: .fatigue)
        case .toothbrushing: return HKObjectType.categoryType(forIdentifier: .toothbrushingEvent)
        case .handwashing: return HKObjectType.categoryType(forIdentifier: .handwashingEvent)
        }
    }
    var displayUnit: HKUnit? {
        switch self {
        case .heartRate, .restingHeartRate, .walkingHR, .recoveryHR, .respiration: return HKUnit.count().unitDivided(by: .minute())
        case .hrv: return .secondUnit(with: .milli)
        case .steps, .floors, .wheelPush, .bmi, .strokes: return .count()
        case .activeEnergy, .basalEnergy, .dietEnergy: return .kilocalorie()
        case .exercise, .standTime, .daylight: return .minute()
        case .walkingDistance, .cyclingDistance, .wheelDistance: return .meterUnit(with: .kilo)
        case .swimDistance, .sixMinute, .runningStride: return .meter()
        case .height, .waist, .walkingStep: return .meterUnit(with: .centi)
        case .weight, .leanMass: return .gramUnit(with: .kilo)
        case .protein, .carbs, .fat, .fiber: return .gram()
        case .caffeine, .sodium: return .gramUnit(with: .milli)
        case .water: return .literUnit(with: .milli)
        case .bodyFat, .oxygen, .walkingAsymmetry, .doubleSupport: return .percent()
        case .temperature, .wristTemp, .waterTemp: return .degreeCelsius()
        case .systolic, .diastolic: return .millimeterOfMercury()
        case .glucose: return HKUnit.gramUnit(with: .milli).unitDivided(by: .literUnit(with: .deci))
        case .walkingSpeed: return HKUnit.meterUnit(with: .kilo).unitDivided(by: .hour())
        case .vo2: return HKUnit.literUnit(with: .milli).unitDivided(by: .gramUnit(with: .kilo)).unitDivided(by: .minute())
        case .runningPower, .cyclingPower: return .watt()
        case .audioEnv, .audioHead: return .decibelAWeightedSoundPressureLevel()
        case .dietaryCalcium, .dietaryChloride, .dietaryCholesterol, .dietaryCopper, .dietaryIron, .dietaryMagnesium, .dietaryManganese, .dietaryNiacin, .dietaryPantothenicAcid, .dietaryPhosphorus, .dietaryPotassium, .dietaryRiboflavin, .dietaryThiamin, .dietaryVitaminB6, .dietaryVitaminC, .dietaryVitaminE, .dietaryZinc: return .gramUnit(with: .milli)
        case .dietaryBiotin, .dietaryChromium, .dietaryFolate, .dietaryIodine, .dietaryMolybdenum, .dietarySelenium, .dietaryVitaminA, .dietaryVitaminB12, .dietaryVitaminD, .dietaryVitaminK: return .gramUnit(with: .micro)
        case .dietaryFatMonounsaturated, .dietaryFatPolyunsaturated, .dietaryFatSaturated, .dietarySugar: return .gram()
        case .distanceDownhillSnowSports, .distanceCrossCountrySkiing, .distancePaddleSports, .distanceRowing, .distanceSkatingSports: return .meterUnit(with: .kilo)
        case .runningSpeed, .cyclingSpeed, .rowingSpeed, .crossCountrySkiingSpeed, .paddleSportsSpeed: return HKUnit.meterUnit(with: .kilo).unitDivided(by: .hour())
        case .cyclingCadence: return HKUnit.count().unitDivided(by: .minute())
        case .runningGroundContactTime: return .secondUnit(with: .milli)
        case .runningVerticalOscillation: return .meterUnit(with: .centi)
        case .cyclingFunctionalThresholdPower: return .watt()
        case .appleMoveTime: return .minute()
        case .numberOfTimesFallen, .inhalerUsage: return .count()
        case .forcedExpiratoryVolume1, .forcedVitalCapacity: return .liter()
        case .peakExpiratoryFlowRate: return HKUnit.liter().unitDivided(by: .minute())
        case .basalBodyTemperature: return .degreeCelsius()
        case .atrialFibrillationBurden: return .percent()
        default: return nil
        }
    }
    func number(_ quantity: HKQuantity?) -> Double? {
        guard let unit = displayUnit, let quantity, quantity.is(compatibleWith:unit) else { return nil }
        let n = quantity.doubleValue(for:unit) * (self == .atrialFibrillationBurden || self == .bodyFat || self == .oxygen || self == .walkingAsymmetry || self == .doubleSupport ? 100 : 1)
        return n.isFinite ? n : nil
    }
}
#endif

/// No request on init, no writes, no persistence, no remote client.
public final class NexusHealthStore {
    public init() {}
    #if os(iOS) && canImport(HealthKit)
    private let store = HKHealthStore()
    private let owner = UUID()
    #endif
    public var isAvailable:Bool {
        #if os(iOS) && canImport(HealthKit)
        return HKHealthStore.isHealthDataAvailable()
        #else
        return false
        #endif
    }
    /// The completion records only types submitted to Apple's read request,
    /// not permission grants (Apple intentionally hides read authorization).
    public struct ReadRequestResult: Sendable {
        public let requested: Set<NexusHealthMetric>
        public let unavailable: Set<NexusHealthMetric>
        public let noNewPromptExpected: Bool
        public let preflightDiagnostic: String?
    }

    @MainActor public func requestRead(_ metrics:Set<NexusHealthMetric>) async throws -> ReadRequestResult {
        #if os(iOS) && canImport(HealthKit)
        guard isAvailable else {throw NexusHealthError.unavailable}
        guard UIApplication.shared.applicationState == .active else {throw NexusHealthError.foregroundRequired}
        // Some optional metrics have no sample type on this OS/device. Do not
        // reject the entire user authorization just because one is unavailable,
        // or assume that two UI metrics cannot describe the same sample type.
        let supported = Set(metrics.filter { $0.sampleType != nil })
        let types = Set<HKObjectType>(supported.compactMap { $0.sampleType })
        guard !types.isEmpty else {throw NexusHealthError.unknownType}
        guard let usage=Bundle.main.object(forInfoDictionaryKey:"NSHealthShareUsageDescription") as? String,
              !usage.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
            throw NexusHealthError.missingUsageDescription
        }
        let preflight: (HKAuthorizationRequestStatus?, String?) = await withCheckedContinuation { continuation in
            store.getRequestStatusForAuthorization(toShare: [], read: types) { value,error in
                if let error {
                    let e=error as NSError
                    continuation.resume(returning:(nil,"\(e.domain) #\(e.code)"))
                } else {
                    continuation.resume(returning:(value,nil))
                }
            }
        }
        try Task.checkCancellation()
        guard UIApplication.shared.applicationState == .active else {throw NexusHealthError.foregroundRequired}
        // Explicitly retain the SDK's Bool completion: false without an error
        // is not a completed authorization request. Success means the sheet
        // finished, never that the user granted individual read permissions.
        let finished: Bool = try await withCheckedThrowingContinuation { continuation in
            store.requestAuthorization(toShare: [], read: types) { success,error in
                if let error { continuation.resume(throwing:error) }
                else { continuation.resume(returning:success) }
            }
        }
        guard finished else { throw NexusHealthError.requestUnsuccessful }
        try Task.checkCancellation()
        let status=preflight.0
        return .init(requested:supported,unavailable:metrics.subtracting(supported),noNewPromptExpected:status == .unnecessary,preflightDiagnostic:preflight.1)
        #else
        throw NexusHealthError.unavailable
        #endif
    }
    public func read(_ metric:NexusHealthMetric,from:Date,to:Date) async throws -> NexusHealthReadout {
        guard from < to else {throw NexusHealthError.invalidRange}
        #if os(iOS) && canImport(HealthKit)
        guard isAvailable else {throw NexusHealthError.unavailable}
        guard let type=metric.sampleType else {throw NexusHealthError.unknownType}
        let limit=5000
        let samples:[HKSample]=try await withCheckedThrowingContinuation { continuation in
            let query=HKSampleQuery(sampleType:type,predicate:HKQuery.predicateForSamples(withStart:from,end:to,options:[]),limit:limit+1,sortDescriptors:[NSSortDescriptor(key:HKSampleSortIdentifierEndDate,ascending:false)]) { _,rows,error in
                if let error {continuation.resume(throwing:error)} else {continuation.resume(returning:rows ?? [])}
            }
            store.execute(query)
        }
        try Task.checkCancellation()
        let clipped=samples.count>limit
        let records=samples.prefix(limit).map { self.record($0,metric) }
        return NexusHealthReadout(records:records,note:clipped ? "仅列最近 5000 条，缩小日期范围可查看未列记录。" : records.isEmpty ? "暂无可读取记录；可能未记录或未允许读取。" : nil,isTruncated:clipped)
        #else
        throw NexusHealthError.unavailable
        #endif
    }
    /// Explicit, one-record read. HealthKit only supplies the leads captured by this recording.
    public func ecgMeasurements(recordID:String) async throws -> [NexusECGPoint] {
        #if os(iOS) && canImport(HealthKit)
        guard isAvailable else {throw NexusHealthError.unavailable}
        guard let id=UUID(uuidString:recordID) else{return []}
        let sample:HKElectrocardiogram?=try await withCheckedThrowingContinuation { continuation in
            let q=HKSampleQuery(sampleType:HKObjectType.electrocardiogramType(),predicate:HKQuery.predicateForObject(with:id),limit:1,sortDescriptors:nil) { _,list,error in
                if let error {continuation.resume(throwing:error)}else{continuation.resume(returning:list?.first as? HKElectrocardiogram)}
            }
            store.execute(q)
        }
        guard let sample else{return []}
        guard sample.numberOfVoltageMeasurements<=100000 else{throw NexusHealthError.tooMany}
        try Task.checkCancellation()
        let points:[NexusECGPoint]=try await withCheckedThrowingContinuation { continuation in
            let buffer=NexusVoltageBuffer()
            let query=HKElectrocardiogramQuery(sample) { _,result in
                switch result {
                case .measurement(let m):
                    if let q=m.quantity(for:.appleWatchSimilarToLeadI) {
                        let mv=q.doubleValue(for:.voltUnit(with:.milli))
                        if mv.isFinite,m.timeSinceSampleStart.isFinite{buffer.append(.init(seconds:m.timeSinceSampleStart,millivolts:mv))}
                    }
                case .done:continuation.resume(returning:buffer.result())
                case .error(let error):continuation.resume(throwing:error)
                @unknown default:break
                }
            }
            store.execute(query)
        }
        try Task.checkCancellation()
        return points
        #else
        throw NexusHealthError.unavailable
        #endif
    }
    /// Session-local history cursor. Never serialize, persist or pass to a different metric/range.
    /// Reopen with nil after returning from background or changing privacy scope.
    public func historyPage(_ metric:NexusHealthMetric,from:Date,to:Date,cursor:NexusHealthCursor?=nil,limit:Int=500) async throws -> NexusHealthPage {
        guard from < to else {throw NexusHealthError.invalidRange}
        #if os(iOS) && canImport(HealthKit)
        guard isAvailable else {throw NexusHealthError.unavailable}
        guard let type=metric.sampleType else {throw NexusHealthError.unknownType}
        if let cursor {guard cursor.metric == metric && cursor.from == from && cursor.to == to && cursor.owner == owner else {throw NexusHealthError.cursorMismatch}}
        let n=max(1,min(1000,limit))
        let result:NexusHealthPage = try await withCheckedThrowingContinuation { continuation in
            let query=HKAnchoredObjectQuery(type:type,predicate:HKQuery.predicateForSamples(withStart:from,end:to,options:[]),anchor:cursor?.anchor,limit:n) { _,samples,deleted,anchor,error in
                if let error {continuation.resume(throwing:error);return}
                let items=(samples ?? []).map{self.record($0,metric)},gone=(deleted ?? []).map{$0.uuid.uuidString}
                let next=anchor.map{NexusHealthCursor(metric:metric,from:from,to:to,owner:self.owner,anchor:$0)}
                if next == nil && (!items.isEmpty || !gone.isEmpty) {continuation.resume(throwing:NexusHealthError.cursorMismatch);return}
                continuation.resume(returning:NexusHealthPage(records:items,deletedIDs:gone,next:next,hasMore:next != nil && items.count+gone.count>=n))
            }
            store.execute(query)
        }
        try Task.checkCancellation()
        return result
        #else
        throw NexusHealthError.unavailable
        #endif
    }
    public func daily(_ metric:NexusHealthMetric,from:Date,to:Date,calendar:Calendar) async throws -> [NexusHealthDay] {
        guard from < to else {throw NexusHealthError.invalidRange}
        #if os(iOS) && canImport(HealthKit)
        guard isAvailable else {throw NexusHealthError.unavailable}
        guard metric.supportsDailySummary else {return []}
        if let qt=metric.sampleType as? HKQuantityType {
            let option:HKStatisticsOptions
            switch metric.mode {case "sum":option = .cumulativeSum;case "latest":option = .mostRecent;default:option = .discreteAverage}
            let anchor=calendar.startOfDay(for:from)
            // Enumerate local days in the caller's zone; set calendar and zone explicitly on components.
            var interval=DateComponents(); interval.calendar=calendar;interval.timeZone=calendar.timeZone;interval.day=1
            return try await withCheckedThrowingContinuation { continuation in
                let query=HKStatisticsCollectionQuery(quantityType:qt,quantitySamplePredicate:HKQuery.predicateForSamples(withStart:from,end:to,options:[]),options:option,anchorDate:anchor,intervalComponents:interval)
                query.initialResultsHandler={_,collection,error in
                    if let error {continuation.resume(throwing:error);return}
                    var values:[NexusHealthDay]=[]
                    collection?.enumerateStatistics(from:from,to:to) { stat,_ in
                        guard stat.startDate < to,stat.endDate > from else {return}
                        let q:HKQuantity?
                        switch metric.mode {case "sum":q=stat.sumQuantity();case "latest":q=stat.mostRecentQuantity();default:q=stat.averageQuantity()}
                        if let n=metric.number(q) {values.append(NexusHealthDay(date:stat.startDate,value:n))}
                    }
                    continuation.resume(returning:values)
                }
                store.execute(query)
            }
        }
        let lo=metric == .sleep ? calendar.date(byAdding:.day,value:-1,to:from) ?? from : from
        let data=try await read(metric,from:lo,to:to)
        guard !data.isTruncated else {throw NexusHealthError.tooMany}
        return NexusHealthAnalytics.durationDays(metric,records:data.records,calendar:calendar,from:from,to:to)
        #else
        throw NexusHealthError.unavailable
        #endif
    }
    #if os(iOS) && canImport(HealthKit)
    private func record(_ obj:HKSample,_ metric:NexusHealthMetric)->NexusHealthRecord {
        var value:Double?, label:String?
        if let q=obj as? HKQuantitySample {value=metric.number(q.quantity)}
        else if let item=obj as? HKCategorySample {
            if metric == .sleep {
                switch HKCategoryValueSleepAnalysis(rawValue:item.value) {
                case .inBed: label="inBed"
                case .awake: label="awake"
                case .asleepCore: label="core"
                case .asleepDeep: label="deep"
                case .asleepREM: label="REM"
                case .asleepUnspecified: label="asleepUnspecified"
                default: label="未知分类（"+String(item.value)+"）"
                }
            } else {
                if metric.mode == "duration" { value=max(0,obj.endDate.timeIntervalSince(obj.startDate)/60) }
                if metric == .menstrual {
                    switch HKCategoryValueMenstrualFlow(rawValue:item.value) {case .unspecified:label="未指定";case .light:label="量少";case .medium:label="中等";case .heavy:label="量多";case .none?:label="无";default:label="未知分类（"+String(item.value)+"）"}
                } else if metric == .headache || metric == .fatigue {
                    switch HKCategoryValueSeverity(rawValue:item.value) {case .unspecified:label="未指定";case .notPresent:label="未出现";case .mild:label="轻";case .moderate:label="中";case .severe:label="重";default:label="未知分类（"+String(item.value)+"）"}
                } else {label=metric.mode == "raw" ? metric.title + "（来源类别 " + String(item.value) + "）" : metric.title}
            }
        } else if let ecg=obj as? HKElectrocardiogram {
            let hz=ecg.samplingFrequency?.doubleValue(for:.hertz())
            label="单次心电记录，\(ecg.numberOfVoltageMeasurements) 个测量点"
            if let hz {label=(label ?? "")+"，\(String(format:"%.1f",hz)) Hz"}
            if let hr=ecg.averageHeartRate {label=(label ?? "")+"，平均 \(String(format:"%.0f",hr.doubleValue(for:HKUnit.count().unitDivided(by:.minute())))) 次/分"}
        } else if let audiogram=obj as? HKAudiogramSample {
            func ear(_ q:HKQuantity?)->String {guard let q else{return "未记录"};return String(format:"%.0f",q.doubleValue(for:.decibelHearingLevel()))}
            let points=audiogram.sensitivityPoints.sorted{$0.frequency.doubleValue(for:.hertz())<$1.frequency.doubleValue(for:.hertz())}
            label=points.isEmpty ? "没有可展现的听阈频点" : points.map { p in
                "\(String(format:"%.0f",p.frequency.doubleValue(for:.hertz()))) Hz：左 \(ear(p.leftEarSensitivity))、右 \(ear(p.rightEarSensitivity)) dB HL"
            }.joined(separator:"；")
        } else if let workout=obj as? HKWorkout {
            value=workout.duration/60
            switch workout.workoutActivityType {case .walking:label="步行";case .running:label="跑步";case .cycling:label="骑行";case .swimming:label="游泳";case .yoga:label="瑜伽";case .traditionalStrengthTraining,.functionalStrengthTraining:label="力量训练";default:label="运动类型 "+String(workout.workoutActivityType.rawValue)}
        }
        let zone=(obj.metadata?[HKMetadataKeyTimeZone] as? String) ?? (obj.metadata?[HKMetadataKeyTimeZone] as? TimeZone)?.identifier
        return NexusHealthRecord(id:obj.uuid.uuidString,metric:metric,start:obj.startDate,end:obj.endDate,value:value,label:label,source:obj.sourceRevision.source.name,device:obj.device?.model,timeZone:zone,isManual:(obj.metadata?[HKMetadataKeyWasUserEntered] as? NSNumber)?.boolValue,sourceID:obj.sourceRevision.source.bundleIdentifier)
    }
    #endif
}

public final class NexusHealthCursor {
    #if os(iOS) && canImport(HealthKit)
    fileprivate let metric:NexusHealthMetric,from:Date,to:Date,owner:UUID,anchor:HKQueryAnchor
    fileprivate init(metric:NexusHealthMetric,from:Date,to:Date,owner:UUID,anchor:HKQueryAnchor) {
        self.metric=metric;self.from=from;self.to=to;self.owner=owner;self.anchor=anchor
    }
    #else
    private init() {}
    #endif
}
public struct NexusHealthPage {
    public let records:[NexusHealthRecord],deletedIDs:[String],next:NexusHealthCursor?,hasMore:Bool
}

#if os(iOS) && canImport(HealthKit)
private final class NexusVoltageBuffer: @unchecked Sendable {
    private let lock=NSLock()
    private var rows=[NexusECGPoint]()
    func append(_ p:NexusECGPoint){lock.lock();defer{lock.unlock()};rows.append(p)}
    func result()->[NexusECGPoint]{lock.lock();defer{lock.unlock()};return rows}
}
#endif
