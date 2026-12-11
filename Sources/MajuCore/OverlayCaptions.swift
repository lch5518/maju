import Foundation

extension Caption {
    /// 이전 번역으로 남길 수 있는지: 최종 원문이고, 지금 원문 버전의 번역이 끝났고, 비어 있지 않음.
    /// 인식 중인 줄, "번역 중…"·실패 같은 자리 표시, 교정 뒤 재번역을 기다리는 줄은 아닙니다.
    /// 교정 확인 중(`.checking`)인 줄은 이미 끝난 번역이 있으므로 남길 수 있습니다.
    public var hasFinishedTranslation: Bool {
        isFinal && translationStatus == .done && isTranslationCurrent
            && !translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// 항상 위 자막 창에 보일 자막 (순수 규칙. 메모리의 자막 목록에서만 계산하고 따로 저장하지 않습니다).
///
/// 지금 자막(마지막 자막)과 **바로 앞 자막 하나**(ID 가 다른 바로 앞 차례)만 봅니다. 더 오래된 자막은 보지 않습니다.
/// - 바로 앞 자막의 번역이 끝났으면(`hasFinishedTranslation`) 그 자막이 `previous`(위의 작은 한 줄)이고,
///   `active` 는 지금 자막 하나입니다.
/// - 아직 끝나지 않았으면(인식·번역이 들어오는 중, "번역 중…", 실패) 작은 줄은 비우고, 그 자막을 지금 자막 위에
///   크게(보조색) 함께 둡니다. 그 자막이 끝나면 그때 작은 줄로 올라갑니다. 같은 자막을 두 곳에 쓰지 않습니다.
/// - 그래서 번역이 늦거나 실패한 차례 뒤에 더 오래된 차례(예: 몇 차례 전의 "감사합니다.")가 작은 줄에 계속
///   남지 않고, 오래된 자막의 번역이 늦게 끝나도 작은 줄로 되살아나지 않습니다.
/// - 자막 ID 로 차례를 세므로 지금 자막의 중간 결과·번역 갱신·최종·교정은 작은 줄을 바꾸지 않습니다. 바로 앞 자막이
///   교정되면 같은 줄에서 교정 뒤 번역으로 바뀝니다. 인식 중이던 지금 자막이 철회되면 그 앞 자막이 지금 자막이 됩니다.
/// - 자막을 모두 지우면(`CaptionStore.clear`) 둘 다 비어 이전 번역도 사라집니다.
public struct OverlayCaptions: Equatable, Sendable {
    public var previous: Caption?
    public var active: [Caption]

    public init(previous: Caption? = nil, active: [Caption] = []) {
        self.previous = previous
        self.active = active
    }

    public var current: Caption? { active.last }

    public static func select(_ captions: [Caption]) -> OverlayCaptions {
        guard let current = captions.last else { return OverlayCaptions() }
        guard captions.count > 1 else { return OverlayCaptions(active: [current]) }
        let prior = captions[captions.count - 2]
        return prior.hasFinishedTranslation
            ? OverlayCaptions(previous: prior, active: [current])
            : OverlayCaptions(active: [prior, current])
    }
}
