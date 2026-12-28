import Foundation

/// Cataloguing a public metric does not grant or request access.
public enum NexusHealthMetric: String, CaseIterable, Identifiable, Sendable {
    case sleep
    case heartRate
    case restingHeartRate
    case hrv
    case walkingHR
    case recoveryHR
    case steps
    case activeEnergy
    case basalEnergy
    case exercise
    case standTime
    case floors
    case walkingDistance
    case cyclingDistance
    case swimDistance
    case wheelDistance
    case wheelPush
    case workouts
    case weight
    case height
    case bodyFat
    case leanMass
    case bmi
    case waist
    case respiration
    case oxygen
    case temperature
    case wristTemp
    case systolic
    case diastolic
    case glucose
    case walkingSpeed
    case walkingStep
    case walkingAsymmetry
    case doubleSupport
    case sixMinute
    case vo2
    case dietEnergy
    case water
    case protein
    case carbs
    case fat
    case fiber
    case caffeine
    case sodium
    case mindful
    case daylight
    case strokes
    case runningPower
    case runningStride
    case cyclingPower
    case waterTemp
    case audioEnv
    case audioHead
    case menstrual
    case headache
    case fatigue
    case toothbrushing
    case handwashing
    case dietaryCalcium
    case dietaryChloride
    case dietaryCholesterol
    case dietaryCopper
    case dietaryIron
    case dietaryMagnesium
    case dietaryManganese
    case dietaryNiacin
    case dietaryPantothenicAcid
    case dietaryPhosphorus
    case dietaryPotassium
    case dietaryRiboflavin
    case dietaryThiamin
    case dietaryVitaminB6
    case dietaryVitaminC
    case dietaryVitaminE
    case dietaryZinc
    case dietaryBiotin
    case dietaryChromium
    case dietaryFolate
    case dietaryIodine
    case dietaryMolybdenum
    case dietarySelenium
    case dietaryVitaminA
    case dietaryVitaminB12
    case dietaryVitaminD
    case dietaryVitaminK
    case dietaryFatMonounsaturated
    case dietaryFatPolyunsaturated
    case dietaryFatSaturated
    case dietarySugar
    case distanceDownhillSnowSports
    case distanceCrossCountrySkiing
    case distancePaddleSports
    case distanceRowing
    case distanceSkatingSports
    case runningSpeed
    case runningGroundContactTime
    case runningVerticalOscillation
    case cyclingSpeed
    case cyclingCadence
    case cyclingFunctionalThresholdPower
    case rowingSpeed
    case crossCountrySkiingSpeed
    case paddleSportsSpeed
    case appleMoveTime
    case numberOfTimesFallen
    case inhalerUsage
    case forcedExpiratoryVolume1
    case forcedVitalCapacity
    case peakExpiratoryFlowRate
    case basalBodyTemperature
    case atrialFibrillationBurden
    case lowHeartRateEvent
    case highHeartRateEvent
    case irregularHeartRhythmEvent
    case lowCardioFitnessEvent
    case environmentalAudioExposureEvent
    case headphoneAudioExposureEvent
    case appleWalkingSteadinessEvent
    case intermenstrualBleeding
    case infrequentMenstrualCycles
    case irregularMenstrualCycles
    case prolongedMenstrualPeriods
    case pregnancy
    case lactation
    case ecg
    case audiogram
    public var id: String { rawValue }
    private var spec: (String,String,String,String) {
        switch self {
        case .dietaryCalcium: return ("钙", "营养", "毫克", "sum")
        case .dietaryChloride: return ("氯", "营养", "毫克", "sum")
        case .dietaryCholesterol: return ("胆固醇", "营养", "毫克", "sum")
        case .dietaryCopper: return ("铜", "营养", "毫克", "sum")
        case .dietaryIron: return ("铁", "营养", "毫克", "sum")
        case .dietaryMagnesium: return ("镁", "营养", "毫克", "sum")
        case .dietaryManganese: return ("锰", "营养", "毫克", "sum")
        case .dietaryNiacin: return ("烟酸", "营养", "毫克", "sum")
        case .dietaryPantothenicAcid: return ("泛酸", "营养", "毫克", "sum")
        case .dietaryPhosphorus: return ("磷", "营养", "毫克", "sum")
        case .dietaryPotassium: return ("钾", "营养", "毫克", "sum")
        case .dietaryRiboflavin: return ("核黄素", "营养", "毫克", "sum")
        case .dietaryThiamin: return ("硫胺素", "营养", "毫克", "sum")
        case .dietaryVitaminB6: return ("维生素B6", "营养", "毫克", "sum")
        case .dietaryVitaminC: return ("维生素C", "营养", "毫克", "sum")
        case .dietaryVitaminE: return ("维生素E", "营养", "毫克", "sum")
        case .dietaryZinc: return ("锌", "营养", "毫克", "sum")
        case .dietaryBiotin: return ("生物素", "营养", "微克", "sum")
        case .dietaryChromium: return ("铬", "营养", "微克", "sum")
        case .dietaryFolate: return ("叶酸", "营养", "微克", "sum")
        case .dietaryIodine: return ("碘", "营养", "微克", "sum")
        case .dietaryMolybdenum: return ("钼", "营养", "微克", "sum")
        case .dietarySelenium: return ("硒", "营养", "微克", "sum")
        case .dietaryVitaminA: return ("维生素A", "营养", "微克", "sum")
        case .dietaryVitaminB12: return ("维生素B12", "营养", "微克", "sum")
        case .dietaryVitaminD: return ("维生素D", "营养", "微克", "sum")
        case .dietaryVitaminK: return ("维生素K", "营养", "微克", "sum")
        case .dietaryFatMonounsaturated: return ("单不饱和脂肪", "营养", "克", "sum")
        case .dietaryFatPolyunsaturated: return ("多不饱和脂肪", "营养", "克", "sum")
        case .dietaryFatSaturated: return ("饱和脂肪", "营养", "克", "sum")
        case .dietarySugar: return ("糖", "营养", "克", "sum")
        case .distanceDownhillSnowSports: return ("下坡雪类运动距离", "训练", "千米", "sum")
        case .distanceCrossCountrySkiing: return ("越野滑雪距离", "训练", "千米", "sum")
        case .distancePaddleSports: return ("划桨距离", "训练", "千米", "sum")
        case .distanceRowing: return ("划船距离", "训练", "千米", "sum")
        case .distanceSkatingSports: return ("滑行运动距离", "训练", "千米", "sum")
        case .runningSpeed: return ("跑步速度", "训练", "千米/时", "mean")
        case .runningGroundContactTime: return ("跑步触地时间", "训练", "毫秒", "mean")
        case .runningVerticalOscillation: return ("跑步垂直振幅", "训练", "厘米", "mean")
        case .cyclingSpeed: return ("骑行速度", "训练", "千米/时", "mean")
        case .cyclingCadence: return ("骑行踏频", "训练", "转/分", "mean")
        case .cyclingFunctionalThresholdPower: return ("骑行功能性阈值功率", "训练", "瓦", "latest")
        case .rowingSpeed: return ("划船速度", "训练", "千米/时", "mean")
        case .crossCountrySkiingSpeed: return ("越野滑雪速度", "训练", "千米/时", "mean")
        case .paddleSportsSpeed: return ("划桨速度", "训练", "千米/时", "mean")
        case .appleMoveTime: return ("活动时间", "活动", "分钟", "sum")
        case .numberOfTimesFallen: return ("跌倒次数", "行动能力", "次", "sum")
        case .inhalerUsage: return ("吸入器使用记录", "呼吸", "次", "sum")
        case .forcedExpiratoryVolume1: return ("一秒用力呼气容积", "呼吸", "升", "latest")
        case .forcedVitalCapacity: return ("用力肺活量", "呼吸", "升", "latest")
        case .peakExpiratoryFlowRate: return ("呼气峰值流量", "呼吸", "升/分", "latest")
        case .basalBodyTemperature: return ("基础体温", "周期", "℃", "latest")
        case .atrialFibrillationBurden: return ("来源记录的房颤负担", "心脏", "%", "raw")
        case .lowHeartRateEvent: return ("低心率事件", "心脏", "事件", "raw")
        case .highHeartRateEvent: return ("高心率事件", "心脏", "事件", "raw")
        case .irregularHeartRhythmEvent: return ("不规则心律通知", "心脏", "事件", "raw")
        case .lowCardioFitnessEvent: return ("低心肺适能通知", "心脏", "事件", "raw")
        case .environmentalAudioExposureEvent: return ("环境音量通知", "听力", "事件", "raw")
        case .headphoneAudioExposureEvent: return ("耳机音量通知", "听力", "事件", "raw")
        case .appleWalkingSteadinessEvent: return ("步行稳定性通知", "行动能力", "事件", "raw")
        case .intermenstrualBleeding: return ("经间期出血", "周期", "事件", "raw")
        case .infrequentMenstrualCycles: return ("低频周期记录", "周期", "事件", "raw")
        case .irregularMenstrualCycles: return ("不规则周期记录", "周期", "事件", "raw")
        case .prolongedMenstrualPeriods: return ("经期延长记录", "周期", "事件", "raw")
        case .pregnancy: return ("妊娠记录", "周期", "事件", "raw")
        case .lactation: return ("哺乳记录", "周期", "事件", "raw")
        case .ecg: return ("单次心电记录", "心脏", "记录", "raw")
        case .audiogram: return ("听力检查", "听力", "记录", "raw")
        case .sleep: return ("睡眠阶段", "睡眠", "分钟", "sleep")
        case .heartRate: return ("心率", "心脏", "次/分", "mean")
        case .restingHeartRate: return ("静息心率", "心脏", "次/分", "mean")
        case .hrv: return ("心率变异性 SDNN", "心脏", "毫秒", "mean")
        case .walkingHR: return ("行走平均心率", "心脏", "次/分", "mean")
        case .recoveryHR: return ("运动后一分钟心率恢复", "心脏", "次/分", "mean")
        case .steps: return ("步数", "活动", "步", "sum")
        case .activeEnergy: return ("活动能量", "活动", "千卡", "sum")
        case .basalEnergy: return ("静息能量", "活动", "千卡", "sum")
        case .exercise: return ("锻炼时长", "活动", "分钟", "sum")
        case .standTime: return ("站立时长", "活动", "分钟", "sum")
        case .floors: return ("已爬楼层", "活动", "层", "sum")
        case .walkingDistance: return ("步行和跑步距离", "活动", "千米", "sum")
        case .cyclingDistance: return ("骑行距离", "活动", "千米", "sum")
        case .swimDistance: return ("游泳距离", "活动", "米", "sum")
        case .wheelDistance: return ("轮椅距离", "活动", "千米", "sum")
        case .wheelPush: return ("轮椅推进次数", "活动", "次", "sum")
        case .workouts: return ("体能训练", "训练", "分钟", "workouts")
        case .weight: return ("体重", "身体测量", "千克", "latest")
        case .height: return ("身高", "身体测量", "厘米", "latest")
        case .bodyFat: return ("体脂率", "身体测量", "%", "latest")
        case .leanMass: return ("去脂体重", "身体测量", "千克", "latest")
        case .bmi: return ("身体质量指数", "身体测量", "kg/m²", "latest")
        case .waist: return ("腰围", "身体测量", "厘米", "latest")
        case .respiration: return ("呼吸频率", "生命体征", "次/分", "mean")
        case .oxygen: return ("血氧饱和度", "生命体征", "%", "mean")
        case .temperature: return ("体温", "生命体征", "℃", "mean")
        case .wristTemp: return ("睡眠腕温", "生命体征", "℃", "mean")
        case .systolic: return ("收缩压", "生命体征", "mmHg", "mean")
        case .diastolic: return ("舒张压", "生命体征", "mmHg", "mean")
        case .glucose: return ("血糖", "生命体征", "mg/dL", "mean")
        case .walkingSpeed: return ("步行速度", "行动能力", "千米/时", "mean")
        case .walkingStep: return ("步长", "行动能力", "厘米", "mean")
        case .walkingAsymmetry: return ("步态不对称", "行动能力", "%", "mean")
        case .doubleSupport: return ("双脚支撑时间", "行动能力", "%", "mean")
        case .sixMinute: return ("六分钟步行距离", "行动能力", "米", "latest")
        case .vo2: return ("有氧适能", "行动能力", "mL/kg/min", "mean")
        case .dietEnergy: return ("膳食能量", "营养", "千卡", "sum")
        case .water: return ("饮水", "营养", "毫升", "sum")
        case .protein: return ("蛋白质", "营养", "克", "sum")
        case .carbs: return ("碳水化合物", "营养", "克", "sum")
        case .fat: return ("脂肪", "营养", "克", "sum")
        case .fiber: return ("膳食纤维", "营养", "克", "sum")
        case .caffeine: return ("咖啡因", "营养", "毫克", "sum")
        case .sodium: return ("钠", "营养", "毫克", "sum")
        case .mindful: return ("正念时长", "身心", "分钟", "duration")
        case .daylight: return ("日照时间", "环境", "分钟", "sum")
        case .strokes: return ("游泳划水次数", "训练", "次", "sum")
        case .runningPower: return ("跑步功率", "训练", "瓦", "mean")
        case .runningStride: return ("跑步步幅", "训练", "米", "mean")
        case .cyclingPower: return ("骑行功率", "训练", "瓦", "mean")
        case .waterTemp: return ("水温", "环境", "℃", "mean")
        case .audioEnv: return ("环境声音暴露", "听力", "dBA", "raw")
        case .audioHead: return ("耳机声音暴露", "听力", "dBA", "raw")
        case .menstrual: return ("月经流量记录", "周期", "类别", "raw")
        case .headache: return ("头痛记录", "症状", "类别", "raw")
        case .fatigue: return ("疲劳记录", "症状", "类别", "raw")
        case .toothbrushing: return ("刷牙记录", "自我护理", "分钟", "duration")
        case .handwashing: return ("洗手记录", "自我护理", "分钟", "duration")
        }
    }
    public var title: String { spec.0 }
    public var category: String { spec.1 }
    public var unit: String { spec.2 }
    var mode: String { spec.3 }
    public var supportsDailySummary: Bool { mode != "raw" }
}

public struct NexusHealthRecord: Identifiable, Sendable {
    public let id:String, metric:NexusHealthMetric, start:Date, end:Date, value:Double?, label:String?, source:String, device:String?, timeZone:String?, isManual:Bool?
    /// Provenance identity, not a unique device ID. Never sent off-device.
    public let sourceID:String
    public init(id:String,metric:NexusHealthMetric,start:Date,end:Date,value:Double?,label:String?=nil,source:String,device:String?=nil,timeZone:String?=nil,isManual:Bool?=nil,sourceID:String?=nil) {
        self.id=id;self.metric=metric;self.start=start;self.end=end;self.value=value;self.label=label;self.source=source;self.device=device;self.timeZone=timeZone;self.isManual=isManual;self.sourceID=sourceID ?? source
    }
}
public struct NexusHealthDay: Identifiable, Sendable {
    public var id:Date {date}
    public let date:Date, value:Double
    public init(date:Date,value:Double) { self.date=date;self.value=value }
}
public struct NexusHealthReadout: Sendable {
    public let records:[NexusHealthRecord], note:String?, isTruncated:Bool
    public init(records:[NexusHealthRecord],note:String?=nil,isTruncated:Bool=false){self.records=records;self.note=note;self.isTruncated=isTruncated}
}
public enum NexusHealthError: LocalizedError {
    case unavailable, unknownType, missingUsageDescription, invalidRange, tooMany, cursorMismatch, foregroundRequired, requestUnsuccessful
    public var errorDescription:String? {switch self {
    case .unavailable:return "此设备没有可用的健康资料服务。"
    case .unknownType:return "此系统不支持所选数据类型。"
    case .missingUsageDescription:return "安装包缺少 Apple 健康读取声明，需要更新安装包。"
    case .foregroundRequired:return "请保持天枢在前台并重新发起本机系统授权。"
    case .requestUnsuccessful:return "Apple 未完成此次读取授权请求；未记录为已申请。"
    case .invalidRange:return "请选择起始时间早于结束时间的日期范围。"
    case .cursorMismatch:return "读取范围或会话已改变，请从头载入记录。"
    case .tooMany:return "该范围的记录过多，汇总可能不完整。请缩短日期范围后重试。"
    }}
}

/// In-memory only, rebuilt on privacy/scene changes. Same UUID updates replace, tombstones win.
public struct NexusHealthHistoryIndex {
    public private(set) var recordsByID:[String:NexusHealthRecord]=[:]
    public init(){}
    public mutating func apply(records:[NexusHealthRecord],deletedIDs:[String]){
        for record in records { recordsByID[record.id]=record }
        for id in deletedIDs { recordsByID.removeValue(forKey:id) }
    }
    public var newestFirst:[NexusHealthRecord]{ recordsByID.values.sorted{a,b in a.end == b.end ? a.id<b.id : a.end>b.end} }
}

public struct NexusECGPoint: Sendable {public let seconds:Double,millivolts:Double}
