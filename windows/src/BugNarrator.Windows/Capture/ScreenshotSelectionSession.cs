using BugNarrator.Core.Workflow;
using BugNarrator.Windows.Services.Capture;

namespace BugNarrator.Windows.Capture;

/// <summary>
/// Shared drag state for the one-window-per-monitor overlay (#1192, #1133).
///
/// Every window reports the cursor in physical screen pixels, so one drag can cross monitor
/// boundaries without any window knowing its neighbours' scales: the selection is the bounding
/// box of the drag's parts that land on a monitor, already in the pixels CopyFromScreen wants, and
/// each window draws its own piece of it in its own DIPs through
/// <see cref="ScreenshotCaptureGeometry.LocalRectFor"/>. A drag smaller than the minimum is a
/// cancel, as before.
/// </summary>
internal sealed class ScreenshotSelectionSession
{
    private const double MinimumSelectionSize = 6;

    private readonly List<ScreenshotSelectionOverlayWindow> windows = new();

    public ScreenshotSelectionSession(IReadOnlyList<MonitorGeometry> monitors)
    {
        Monitors = monitors;
        SelectionResult = new ScreenshotSelectionResult(
            ScreenshotSelectionStatus.Cancelled,
            Selection: null);
    }

    public IReadOnlyList<MonitorGeometry> Monitors { get; }

    public ScreenshotSelectionResult SelectionResult { get; private set; }

    /// <summary>The drag so far in physical pixels; null before a drag or after one ends.</summary>
    public PhysicalRect? CurrentSelection { get; private set; }

    public bool IsDragging { get; private set; }

    /// <summary>
    /// Raised exactly once, after the overlay windows are closed, with the result the caller
    /// awaits. The windows are shown without a modal dialog now, so this is what ends the call.
    /// </summary>
    public event Action<ScreenshotSelectionResult>? Finished;

    internal void Register(ScreenshotSelectionOverlayWindow window) => windows.Add(window);

    public void BeginDrag(PhysicalPoint start)
    {
        IsDragging = true;
        dragStart = start;
        CurrentSelection = ScreenshotCaptureGeometry.SelectionBetween(start, start);
        Redraw();
    }

    public void UpdateDrag(PhysicalPoint current)
    {
        if (!IsDragging)
        {
            return;
        }

        CurrentSelection = ScreenshotCaptureGeometry.SelectionBetween(dragStart, current);
        Redraw();
    }

    /// <summary>
    /// The production path from a finished drag (physical cursor positions) to the selection the
    /// capture service uses; internal so the geometry tests can drive it without synthesizing mouse
    /// input.
    /// </summary>
    internal void CompleteDrag(PhysicalPoint start, PhysicalPoint end)
    {
        IsDragging = false;
        var selection = ScreenshotCaptureGeometry.ClampToMonitors(
            ScreenshotCaptureGeometry.SelectionBetween(start, end),
            Monitors);
        if (selection.Width < MinimumSelectionSize || selection.Height < MinimumSelectionSize)
        {
            Cancel();
            return;
        }

        SelectionResult = new ScreenshotSelectionResult(
            ScreenshotSelectionStatus.Selected,
            new ScreenshotSelection(selection.X, selection.Y, selection.Width, selection.Height));
        Finish();
    }

    public void Cancel()
    {
        if (finished)
        {
            // The windows are closing as part of finishing, and WPF raises Closed synchronously
            // inside Close(): a window closed during that sweep must not overwrite the result the
            // drag already produced, or every successful selection would be reported as cancelled.
            return;
        }

        IsDragging = false;
        SelectionResult = new ScreenshotSelectionResult(
            ScreenshotSelectionStatus.Cancelled,
            Selection: null);
        Finish();
    }

    private PhysicalPoint dragStart;
    private bool finished;

    private void Finish()
    {
        if (finished)
        {
            return;
        }

        finished = true;
        // Take the result before the windows close: WPF raises Closed synchronously inside Close(),
        // and whatever those handlers do must not change what the caller is told.
        var result = SelectionResult;
        CloseAll();
        Finished?.Invoke(result);
    }

    private void Redraw()
    {
        foreach (var window in windows)
        {
            window.RedrawSelection();
        }
    }

    private void CloseAll()
    {
        foreach (var window in windows)
        {
            window.CloseFromSession();
        }
    }
}
