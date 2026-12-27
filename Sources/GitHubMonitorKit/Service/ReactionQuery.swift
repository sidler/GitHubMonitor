import Foundation

/// Reactions on comments: reading them, adding one, taking it back.
public enum ReactionQuery {
    public static let fields = "viewerCanReact reactionGroups { content viewerHasReacted reactors { totalCount } }"

    public static func document(adding: Bool) -> String {
        let mutation = adding ? "addReaction" : "removeReaction"
        return """
        mutation($id: ID!, $content: ReactionContent!) {
          \(mutation)(input: { subjectId: $id, content: $content }) { clientMutationId }
        }
        """
    }

    /// GitHub names all eight kinds, most of them with nobody behind them.
    static func reactions(from node: [String: Any]) -> [Reaction] {
        (node["reactionGroups"] as? [[String: Any]] ?? []).compactMap { group in
            guard let kind = (group["content"] as? String).flatMap(Reaction.Kind.init(rawValue:)),
                let count = (group["reactors"] as? [String: Any])?["totalCount"] as? Int, count > 0
            else { return nil }
            return Reaction(kind: kind, count: count, isMine: group["viewerHasReacted"] as? Bool ?? false)
        }
    }
}
