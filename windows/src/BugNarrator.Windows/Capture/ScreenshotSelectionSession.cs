using BugNarrator.Core.Workflow;
using BugNarrator.Windows.Services.Capture;
using System.Collections.Generic;
using System.Windows;

namespace BugNarrator.Windows.Capture;

/// <summary>
/// Shared drag state for the one-window-per-monitor overlay (#1192).
///
/// Every window measures its mouse points in the shared logical space — its own monitor's logical
/// origin plus the point — so one drag can cross monitor boundaries without any window knowing its
/// neighbours' scales. The final selection is expressed in physical virtual-screen coordinates
/// through <see cref="ScreenshotCaptureGeometry.ToPhysicalPerMonitor"/>: each monitor's piece is
/// scaled by that monitor's own DPI and placed at the monitor's physical origin, and the capture
/// selection is the pieces' bounding rectangle (a drag on one monitor is exactly that monitor's
/// piece). A drag smaller than the minimum is a cancel, as before.
/// </summary>
internal sealed class ScreenshotSelectionSession
{
    internal readonly record struct LogicalPoint(double X, double Y);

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

    /// <summary>The drag so far in shared logical coordinates; null before a drag or after one ends.</summary>
    public LogicalRect? CurrentSelection { get; private set; }

    public bool IsDragging { get; private set; }

    internal void Register(ScreenshotSelectionOverlayWindow window) => windows.Add(window);

    public void BeginDrag(LogicalPoint start)
    {
        IsDragging = true;
        dragStart = start;
        CurrentSelection = new LogicalRect(start.X, start.Y, 0, 0);
        Redraw();
    }

    public void UpdateDrag(LogicalPoint current)
    {
        if (!IsDragging)
        {
            return;
        }

        CurrentSelection = RectBetween(dragStart, current);
        Redraw();
    }

    /// <summary>
    /// The production path from a finished drag (shared logical coordinates) to the physical
    /// virtual-screen selection the capture service uses; internal so the geometry tests can drive
    /// it without synthesizing mouse input.
    /// </summary>
    internal void CompleteDrag(LogicalPoint start, LogicalPoint end)
    {
        IsDragging = false;
        var selection = RectBetween(start, end);
        if (selection.Width < MinimumSelectionSize || selection.Height < MinimumSelectionSize)
        {
            Cancel();
            return;
        }

        // Each monitor's piece is that monitor's native pixels at its physical origin; the
        // capture selection is their bounding rectangle in the virtual screen (#1186, #1192).
        var parts = ScreenshotCaptureGeometry.ToPhysicalPerMonitor(selection, Monitors);
        if (parts.Count == 0)
        {
            Cancel();
            return;
        }

        var left = int.MaxValue;
        var top = int.MaxValue;
        var right = int.MinValue;
        var bottom = int.MinValue;
        foreach (var part in parts)
        {
            left = Math.Min(left, part.Physical.X);
            top = Math.Min(top, part.Physical.Y);
            right = Math.Max(right, part.Physical.X + part.Physical.Width);
            bottom = Math.Max(bottom, part.Physical.Y + part.Physical.Height);
        }

        SelectionResult = new ScreenshotSelectionResult(
            ScreenshotSelectionStatus.Selected,
            new ScreenshotSelection(left, top, right - left, bottom - top));
        CloseAll();
    }

    public void Cancel()
    {
        IsDragging = false;
        SelectionResult = new ScreenshotSelectionResult(
            ScreenshotSelectionStatus.Cancelled,
            Selection: null);
        CloseAll();
    }

    private LogicalPoint dragStart;

    private static LogicalRect RectBetween(LogicalPoint start, LogicalPoint end) => new(
        Math.Min(start.X, end.X),
        Math.Min(start.Y, end.Y),
        Math.Abs(end.X - start.X),
        Math.Abs(end.Y - start.Y));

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
