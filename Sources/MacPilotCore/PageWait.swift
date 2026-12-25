/// Wann eine Webseite noch einmal gelesen werden muss.
public enum PageWait {
    /// Wenige Elemente sind in Ordnung, sobald zwei Lesungen dieselbe Anzahl liefern.
    public static func needsReread(loaded: Bool, count: Int, previous: Int) -> Bool {
        !loaded || (count < 15 && (count == 0 || count != previous))
    }
}
