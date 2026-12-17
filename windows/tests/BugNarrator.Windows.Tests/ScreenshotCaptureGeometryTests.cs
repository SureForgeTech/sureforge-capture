using System.Windows;
using BugNarrator.Core.Workflow;
using BugNarrator.Windows.Capture;
using BugNarrator.Windows.Services.Capture;
using Xunit;

namespace BugNarrator.Windows.Tests;

/// <summary>
/// WIN-014 checklist row 5, automation half (#1134, #1133): capture geometry. The drag is
/// measured in physical pixels, so the saved PNG is the dragged region in those pixels, and each
/// overlay window draws its own piece of the selection in its own DIPs.
/// </summary>
public sealed class ScreenshotCaptureGeometryTests
{
    [Theory]
    [InlineData(1.25, 100, 60, 125, 75)]
    [InlineData(1.5, 100, 60, 150, 90)]
    [InlineData(1.25, 333, 111, 416, 139)]   // rounding, not truncation: 416.25 → 416, 138.75 → 139
    [InlineData(1.0, 100, 60, 100, 60)]
    public void CaptureUnderEmulatedScale_ProducesABitmapOfTheDraggedRegionInPhysicalPixels(
        double scale, double logicalWidth, double logicalHeight, int expectedWidth, int expectedHeight)
    {
        // The overlay's drag, in DIPs, at an offset so origin scaling is exercised too.
        var logical = new LogicalRect(40, 24, logicalWidth, logicalHeight);

        var physical = ScreenshotCaptureGeometry.ToPhysical(logical, scale, scale);

        Assert.Equal((int)Math.Round(40 * scale), physical.X);
        Assert.Equal((int)Math.Round(24 * scale), physical.Y);
        Assert.Equal(expectedWidth, physical.Width);
        Assert.Equal(expectedHeight, physical.Height);

        // DesktopScreenshotImageCaptureService allocates the bitmap and CopyFromScreen block from
        // the selection verbatim, so the PNG has exactly this size — never the logical one.
        var selection = new ScreenshotSelection(physical.X, physical.Y, physical.Width, physical.Height);
        Assert.Equal((expectedWidth, expectedHeight), (selection.Width, selection.Height));
        if (scale != 1.0)
        {
            Assert.NotEqual((int)logicalWidth, selection.Width);
        }
    }

    [Theory]
    [InlineData(1.0)]
    [InlineData(1.25)]
    [InlineData(1.5)]
    public void Overlay_ReportsTheDraggedRegionInPhysicalPixels(double scale)
    {
        // The production path: ScreenshotSelectionSession.CompleteDrag with physical cursor
        // positions. The monitor's scale changes how a window draws the rectangle, never what the
        // capture service receives (#1133).
        var selection = OnStaThread(() =>
        {
            var monitor = MonitorGeometry.FromLogical(new LogicalRect(0, 0, 1280, 800), scale);
            var session = new ScreenshotSelectionSession([monitor]);
            session.CompleteDrag(new PhysicalPoint(40, 24), new PhysicalPoint(140, 84));
            return session.SelectionResult;
        });

        Assert.NotNull(selection);
        Assert.Equal(ScreenshotSelectionStatus.Selected, selection!.Status);
        Assert.Equal(
            (40, 24, 100, 60),
            (selection.Selection!.Value.X,
             selection.Selection.Value.Y,
             selection.Selection.Value.Width,
             selection.Selection.Value.Height));
    }

    [Fact]
    public void Overlay_WithATinyDrag_CancelsInsteadOfCapturing()
    {
        var selection = OnStaThread(() =>
        {
            var monitor = MonitorGeometry.FromLogical(new LogicalRect(0, 0, 1280, 800), 1.5);
            var session = new ScreenshotSelectionSession([monitor]);
            session.CompleteDrag(new PhysicalPoint(10, 10), new PhysicalPoint(13, 13));
            return session.SelectionResult;
        });

        Assert.NotEqual(ScreenshotSelectionStatus.Selected, selection?.Status);
    }

    [Fact]
    public void CrossMonitorDrag_ReportsTheDragItselfAndEachWindowDrawsItsOwnPiece()
    {
        // Primary at 100 % on the left, secondary at 150 % to its right, each in its own DPI space
        // now that the manifest declares PerMonitorV2 (#1192). The physical bounds are what
        // EnumDisplayMonitors reports; the logical bounds are where each window is placed.
        var primary = new MonitorGeometry(new LogicalRect(0, 0, 1920, 1080), new PhysicalRect(0, 0, 1920, 1080), 1.0);
        var secondary = new MonitorGeometry(new LogicalRect(1280, 0, 1280, 720), new PhysicalRect(1920, 0, 1920, 1080), 1.5);
        var monitors = new[] { primary, secondary };

        var (firstBounds, secondBounds, reported) = OnStaThread(() =>
        {
            var session = new ScreenshotSelectionSession(monitors);
            var first = new ScreenshotSelectionOverlayWindow(primary, session);
            var second = new ScreenshotSelectionOverlayWindow(secondary, session);
            session.CompleteDrag(new PhysicalPoint(1840, 100), new PhysicalPoint(2040, 200));
            return (new LogicalRect(first.Left, first.Top, first.Width, first.Height),
                    new LogicalRect(second.Left, second.Top, second.Width, second.Height),
                    session.SelectionResult.Selection);
        });

        // Each window is placed from its own 96-DPI rectangle: the scaled secondary's window sits at
        // (1280,0) in WPF's space, which WPF converts back to device (1920,0) at its 1.5 scale.
        Assert.Equal(new LogicalRect(0, 0, 1920, 1080), firstBounds);
        Assert.Equal(new LogicalRect(1280, 0, 1280, 720), secondBounds);

        // The capture selection is the drag itself, in physical pixels — not a scaled version of
        // it, which is what the shared-logical-space mapping produced (#1133).
        Assert.Equal(new ScreenshotSelection(1840, 100, 200, 100), reported);

        // And each window draws its own piece of it, in its own DIPs.
        Assert.Equal(
            new LogicalRect(1840, 100, 80, 100),
            ScreenshotCaptureGeometry.LocalRectFor(new PhysicalRect(1840, 100, 200, 100), primary));
        var onSecondary = ScreenshotCaptureGeometry.LocalRectFor(new PhysicalRect(1840, 100, 200, 100), secondary);
        Assert.NotNull(onSecondary);
        // Assert.NotNull does not unwrap the nullable struct, so the value is taken explicitly.
        var piece = onSecondary.Value;
        Assert.Equal(0, piece.X, 3);
        Assert.Equal(120 / 1.5, piece.Width, 3);
    }

    [Fact]
    public void AWindowClosedDuringShutdown_DoesNotOverwriteTheResult()
    {
        // WPF raises Closed synchronously inside Close(), so the window's handler fires while
        // Finish() is still sweeping the windows. It must not turn a completed selection into a
        // cancel, or no screenshot could ever be captured.
        var (result, published) = OnStaThread(() =>
        {
            var monitor = MonitorGeometry.FromLogical(new LogicalRect(0, 0, 1280, 800), 1.5);
            var session = new ScreenshotSelectionSession([monitor]);
            var seen = new List<ScreenshotSelectionResult>();
            session.Finished += seen.Add;
            session.CompleteDrag(new PhysicalPoint(40, 24), new PhysicalPoint(140, 84));
            session.Cancel();
            return (session.SelectionResult, seen);
        });

        Assert.Equal(ScreenshotSelectionStatus.Selected, result.Status);
        Assert.Equal(ScreenshotSelectionStatus.Selected, Assert.Single(published).Status);
    }

    [Fact]
    public void VirtualScreen_WithANegativeOriginMonitor_KeepsTheOffset()
    {
        // A monitor to the left of the primary has a negative logical X; the overlay's Left must be negative too.
        var leftMonitor = new MonitorGeometry(new LogicalRect(-1280, 0, 1280, 720));
        var primary = new MonitorGeometry(new LogicalRect(0, 0, 1920, 1080));

        var virtualScreen = ScreenshotCaptureGeometry.VirtualScreen([leftMonitor, primary]);

        Assert.Equal(new LogicalRect(-1280, 0, 3200, 1080), virtualScreen);
        Assert.Equal(new PhysicalRect(-1600, 0, 125, 125), ScreenshotCaptureGeometry.ToPhysical(new LogicalRect(-1280, 0, 100, 100), 1.25, 1.25));
    }

    [Fact]
    public void OverlayWindows_CoverEachMonitorInItsOwnDpiSpace()
    {
        var windows = OnStaThread(() =>
        {
            var primary = new MonitorGeometry(new LogicalRect(0, 0, 1920, 1080), new PhysicalRect(0, 0, 1920, 1080), 1.0);
            var secondary = new MonitorGeometry(new LogicalRect(1280, 0, 1280, 720), new PhysicalRect(1920, 0, 1920, 1080), 1.5);
            var session = new ScreenshotSelectionSession([primary, secondary]);
            var first = new ScreenshotSelectionOverlayWindow(primary, session);
            var second = new ScreenshotSelectionOverlayWindow(secondary, session);
            return new[]
            {
                (Bounds: new LogicalRect(first.Left, first.Top, first.Width, first.Height), first.Monitor.Scale),
                (Bounds: new LogicalRect(second.Left, second.Top, second.Width, second.Height), second.Monitor.Scale),
            };
        });

        Assert.Equal(new LogicalRect(0, 0, 1920, 1080), windows[0].Bounds);
        Assert.Equal(1.0, windows[0].Scale);
        Assert.Equal(new LogicalRect(1280, 0, 1280, 720), windows[1].Bounds);
        Assert.Equal(1.5, windows[1].Scale);
    }

    [Fact]
    public void PlacementFor_ConvertsThePhysicalBoundsIntoWpfSpace()
    {
        // WPF places a window from its 96-DPI rectangle: the physical bounds divided by the
        // monitor's own scale. Under mixed scales those rectangles overlap, so they are not
        // asserted to tile — the window pins its device rectangle instead (#1133).
        Assert.Equal(
            new LogicalRect(0, 0, 1920, 1080),
            ScreenMonitorGeometry.PlacementFor(new PhysicalRect(0, 0, 1920, 1080), 1.0));
        Assert.Equal(
            new LogicalRect(1280, 0, 1280, 720),
            ScreenMonitorGeometry.PlacementFor(new PhysicalRect(1920, 0, 1920, 1080), 1.5));

        // A monitor to the left of the primary keeps its negative origin.
        Assert.Equal(
            new LogicalRect(-640, 0, 640, 360),
            ScreenMonitorGeometry.PlacementFor(new PhysicalRect(-1280, 0, 1280, 720), 2.0));
    }

    private static T OnStaThread<T>(Func<T> action)
    {
        T result = default!;
        Exception? failure = null;
        var thread = new Thread(() =>
        {
            try
            {
                result = action();
            }
            catch (Exception exception)
            {
                failure = exception;
            }
        });
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        thread.Join();
        if (failure is not null)
        {
            throw failure;
        }

        return result;
    }
}
