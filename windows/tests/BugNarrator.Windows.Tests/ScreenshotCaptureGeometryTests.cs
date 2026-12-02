using System.Windows;
using BugNarrator.Core.Workflow;
using BugNarrator.Windows.Capture;
using BugNarrator.Windows.Services.Capture;
using Xunit;

namespace BugNarrator.Windows.Tests;

/// <summary>
/// WIN-014 checklist row 5, automation half (#1134): capture geometry under emulated DPI. The
/// overlay measures drags in DIPs; the saved PNG must be the dragged region in physical pixels.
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
    [InlineData(1.25, 125, 75)]
    [InlineData(1.5, 150, 90)]
    public void Overlay_UnderEmulatedScale_ReportsTheDraggedRegionInPhysicalPixels(double scale, int expectedWidth, int expectedHeight)
    {
        // The production path: ScreenshotSelectionSession.CompleteDrag with the monitor's own
        // scale emulated at the given value. This is what the capture service receives, so a
        // miswired per-monitor conversion in the overlay fails here (#1192).
        var selection = OnStaThread(() =>
        {
            var monitor = MonitorGeometry.FromLogical(new LogicalRect(0, 0, 1280, 800), scale);
            var session = new ScreenshotSelectionSession([monitor]);
            var overlay = new ScreenshotSelectionOverlayWindow(monitor, session);
            session.CompleteDrag(
                new ScreenshotSelectionSession.LogicalPoint(40, 24),
                new ScreenshotSelectionSession.LogicalPoint(140, 84));
            return session.SelectionResult;
        });

        Assert.NotNull(selection);
        Assert.Equal(ScreenshotSelectionStatus.Selected, selection!.Status);
        Assert.Equal((int)Math.Round(40 * scale), selection.Selection!.Value.X);
        Assert.Equal((int)Math.Round(24 * scale), selection.Selection.Value.Y);
        Assert.Equal(expectedWidth, selection.Selection.Value.Width);
        Assert.Equal(expectedHeight, selection.Selection.Value.Height);
    }

    [Fact]
    public void Overlay_WithATinyDrag_CancelsInsteadOfCapturing()
    {
        var selection = OnStaThread(() =>
        {
            var monitor = MonitorGeometry.FromLogical(new LogicalRect(0, 0, 1280, 800), 1.5);
            var session = new ScreenshotSelectionSession([monitor]);
            var overlay = new ScreenshotSelectionOverlayWindow(monitor, session);
            session.CompleteDrag(
                new ScreenshotSelectionSession.LogicalPoint(10, 10),
                new ScreenshotSelectionSession.LogicalPoint(13, 13));
            return session.SelectionResult;
        });

        Assert.NotEqual(ScreenshotSelectionStatus.Selected, selection?.Status);
    }

    [Fact]
    public void ToPhysical_WithFractionalCoordinates_TilesAdjacentRegionsWithoutGapOrOverlap()
    {
        // Mouse positions are fractional DIPs; edges are rounded, not origin and size separately.
        var upper = new LogicalRect(10.3, 5.7, 100.4, 40.6);
        var lower = new LogicalRect(10.3, 46.3, 100.4, 30.2);

        var upperPhysical = ScreenshotCaptureGeometry.ToPhysical(upper, 1.25, 1.25);
        var lowerPhysical = ScreenshotCaptureGeometry.ToPhysical(lower, 1.25, 1.25);

        Assert.Equal(upperPhysical.Y + upperPhysical.Height, lowerPhysical.Y);
        Assert.Equal((int)Math.Round((10.3 + 100.4) * 1.25) - (int)Math.Round(10.3 * 1.25), upperPhysical.Width);
    }

    [Fact]
    public void OverlaySpansTheFullVirtualScreen_AndARegionAcrossTheBoundaryMapsConsistentlyOnBothSides()
    {
        // Primary at 100 % on the left, secondary at 150 % to its right — each in its own DPI
        // space now that the manifest declares PerMonitorV2 (#1192). The physical bounds are
        // authoritative (what EnumDisplayMonitors reports); the logical bounds are the DIP space
        // each overlay window measures in.
        var primary = new MonitorGeometry(new LogicalRect(0, 0, 1920, 1080), new PhysicalRect(0, 0, 1920, 1080), 1.0);
        var secondary = new MonitorGeometry(new LogicalRect(1920, 0, 1280, 720), new PhysicalRect(1920, 0, 1920, 1080), 1.5);
        var monitors = new[] { primary, secondary };

        var virtualScreen = ScreenshotCaptureGeometry.VirtualScreen(monitors);
        Assert.Equal(new LogicalRect(0, 0, 3200, 1080), virtualScreen);

        // A 200 × 100 DIP drag straddling the boundary: 80 DIPs on the primary, 120 on the
        // secondary. Each half is mapped by its OWN scale into native pixels at its monitor's
        // physical origin — the seam lands on the monitors' physical edges.
        var selection = new LogicalRect(1840, 100, 200, 100);
        var parts = ScreenshotCaptureGeometry.ToPhysicalPerMonitor(selection, monitors);
        Assert.Equal(2, parts.Count);
        Assert.Equal(new PhysicalRect(1840, 100, 80, 100), parts[0].Physical);
        Assert.Equal(new PhysicalRect(1920, 150, 180, 150), parts[1].Physical);

        // The production overlay: one window per monitor, and a drag across the boundary reports
        // the pieces' bounding rectangle in physical virtual-screen coordinates.
        var (firstBounds, secondBounds, reported) = OnStaThread(() =>
        {
            var session = new ScreenshotSelectionSession(monitors);
            var first = new ScreenshotSelectionOverlayWindow(primary, session);
            var second = new ScreenshotSelectionOverlayWindow(secondary, session);
            session.CompleteDrag(
                new ScreenshotSelectionSession.LogicalPoint(1840, 100),
                new ScreenshotSelectionSession.LogicalPoint(2040, 200));
            return (new LogicalRect(first.Left, first.Top, first.Width, first.Height),
                    new LogicalRect(second.Left, second.Top, second.Width, second.Height),
                    session.SelectionResult.Selection);
        });

        Assert.Equal(new LogicalRect(0, 0, 1920, 1080), firstBounds);
        Assert.Equal(new LogicalRect(1920, 0, 1280, 720), secondBounds);
        Assert.Equal(new ScreenshotSelection(1840, 100, 260, 200), reported);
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
            var secondary = new MonitorGeometry(new LogicalRect(1920, 0, 1280, 720), new PhysicalRect(1920, 0, 1920, 1080), 1.5);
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
        Assert.Equal(new LogicalRect(1920, 0, 1280, 720), windows[1].Bounds);
        Assert.Equal(1.5, windows[1].Scale);
    }

    [Fact]
    public void MonitorLogicalBounds_TileTheSharedSpace()
    {
        // The shared logical frame keeps origins in the virtual screen's own coordinates and
        // converts only sizes to each monitor's DIPs. The monitors must tile it exactly, or a
        // drag clips to two monitors at once and the capture gains phantom pieces (#1192).
        var primaryPhysical = new PhysicalRect(0, 0, 1920, 1080);
        var secondaryPhysical = new PhysicalRect(1920, 0, 1920, 1080);

        var first = ScreenMonitorGeometry.LogicalBoundsFor(primaryPhysical, 1.0);
        var second = ScreenMonitorGeometry.LogicalBoundsFor(secondaryPhysical, 1.5);

        Assert.Equal(new LogicalRect(0, 0, 1920, 1080), first);
        Assert.Equal(new LogicalRect(1920, 0, 1280, 720), second);
        // Exactly adjacent: no overlap and no gap.
        Assert.Equal(first.X + first.Width, second.X);

        // A drag entirely on the scaled monitor clips to that monitor alone, and lands in its
        // native pixels at its physical origin.
        var parts = ScreenshotCaptureGeometry.ToPhysicalPerMonitor(
            new LogicalRect(2000, 100, 200, 100),
            new[]
            {
                new MonitorGeometry(first, primaryPhysical, 1.0),
                new MonitorGeometry(second, secondaryPhysical, 1.5),
            });

        var part = Assert.Single(parts);
        Assert.Equal(new PhysicalRect(2040, 150, 300, 150), part.Physical);
    }

    [Fact]
    public void ToPhysical_RejectsANonPositiveScale()
    {
        var x = Assert.Throws<ArgumentOutOfRangeException>(() => ScreenshotCaptureGeometry.ToPhysical(new LogicalRect(0, 0, 10, 10), 0, 1));
        var y = Assert.Throws<ArgumentOutOfRangeException>(() => ScreenshotCaptureGeometry.ToPhysical(new LogicalRect(0, 0, 10, 10), 1, -1));

        Assert.Equal("scaleX", x.ParamName);
        Assert.Equal("scaleY", y.ParamName);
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
