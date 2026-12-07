import CoreGraphics

/// How wide the detail pane may be drawn before it would start taking
/// room from the sidebar.
///
/// Its own arithmetic, away from the window, because the thing it has to
/// get right is a sequence rather than a sum: setting the ceiling lays
/// the split view out again, and a layout is what asks for the ceiling.
/// Answer from a measurement that is about to change and the panes
/// visibly resize, which is what opening the window for the first time
/// looked like.
public enum InspectorCap {
    /// The ceiling, or nil where it cannot be known yet.
    ///
    /// Nil rather than a guess. Before the first layout the panes have
    /// no width, and standing a minimum in for the sidebar answers with
    /// a number that is wrong by however much the sidebar was actually
    /// widened to.
    public static func ceiling(
        splitWidth: CGFloat,
        /// What the sidebar is drawn at; 0 where it is collapsed, and
        /// nil where it is there but has not been laid out yet.
        sidebarWidth: CGFloat?,
        listFloor: CGFloat,
        dividers: CGFloat,
        minimum: CGFloat
    ) -> CGFloat? {
        guard splitWidth > 0, let sidebarWidth, listFloor > 0 else { return nil }
        let room = splitWidth - dividers - sidebarWidth - listFloor
        // Never below its own floor: if the window is too narrow for all
        // three at once, that is a fight between the minimums and not
        // something a ceiling should join in on.
        return max(minimum, room)
    }
}
