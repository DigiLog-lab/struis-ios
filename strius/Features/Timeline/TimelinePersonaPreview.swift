#if DEBUG
import SwiftUI

/// Xcode のプレビューで、架空の学習者のタイムラインを見る(シミュレータの `-persona-<名前>` と同じ台帳)。
/// 台帳はメモリの中、AI の返事はモック(`LearnerData(runtime: nil)`)。プレビューの中で問題を送る・撮るもそのまま動く。
/// 学習者の中身は `LedgerFixtures.seedPersona` に書いてある。
private struct TimelinePersonaPreview: View {
    let persona: String
    @State private var learnerData = LearnerData(runtime: nil)
    @State private var coordinator = WorkbookCoordinator()
    @State private var timeline: TimelineStore?

    var body: some View {
        Group {
            if let timeline {
                LearningTimelineView(store: timeline, onOpenUnits: {})
            } else {
                ProgressView()
            }
        }
        .environment(coordinator)
        .task {
            guard timeline == nil else { return }
            await LedgerFixtures.seedWorkbookIfEmpty(learnerData.ledger, persona: persona)
            let store = TimelineStore(ledger: learnerData.ledger, turns: learnerData.turns)
            await store.start()
            timeline = store
        }
    }
}

#Preview("学習者: 始めたばかり") { TimelinePersonaPreview(persona: "fresh") }
#Preview("学習者: 3週間ぶり") { TimelinePersonaPreview(persona: "returning") }
#Preview("学習者: 2か月使い込んだ") { TimelinePersonaPreview(persona: "heavy") }
#endif
