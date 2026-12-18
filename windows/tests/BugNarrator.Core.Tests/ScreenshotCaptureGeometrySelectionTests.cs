using BugNarrator.Core.Workflow;
using Xunit;

namespace BugNarrator.Core.Tests;

/// <summary>
/// The pure geometry behind the overlay (#1134, #1133): a drag is measured in physical pixels, the
/// selection is reduced to the parts that land on a monitor, and each window renders its own piece
/// in its own DIPs.
/// </summary>
public sealed class ScreenshotCaptureGeometrySelectionTests
{
    private static readonly MonitorGeometry Primary =
        new(new LogicalRect(0, 0, 1920, 1080), new PhysicalRect(0, 0, 1920, 1080), 1.0);

    private static readonly MonitorGeometry Secondary =
        new(new LogicalRect(1280, 0, 1280, 720), new PhysicalRect(1920, 0, 1920, 1080), 1.5);

    [Fact]
    public void SelectionBetween_IsTheBoundingRectangleOfTheDrag()
    {
        Assert.Equal(
            new PhysicalRect(1840, 100, 200, 100),
            ScreenshotCaptureGeometry.SelectionBetween(new PhysicalPoint(2040, 200), new PhysicalPoint(1840, 100)));
        Assert.Equal(
            new PhysicalRect(5, 5, 0, 0),
            ScreenshotCaptureGeometry.SelectionBetween(new PhysicalPoint(5, 5), new PhysicalPoint(5, 5)));
    }

    [Fact]
    public void ClampToMonitors_KeepsTheSelectionOnTheDesktop()
    {
        var monitors = new[] { Primary, Secondary };

        // A drag that starts off the desktop to the left is pulled into it.
        Assert.Equal(
            new PhysicalRect(0, 100, 200, 100),
            ScreenshotCaptureGeometry.ClampToMonitors(new PhysicalRect(-50, 100, 250, 100), monitors));

        // The desktop's bounding box ends at x = 3840 (the secondary's right edge).
        Assert.Equal(
            new PhysicalRect(3800, 0, 40, 50),
            ScreenshotCaptureGeometry.ClampToMonitors(new PhysicalRect(3800, 0, 200, 50), monitors));

        // A selection already on the desktop is untouched.
        Assert.Equal(
            new PhysicalRect(100, 100, 200, 100),
            ScreenshotCaptureGeometry.ClampToMonitors(new PhysicalRect(100, 100, 200, 100), monitors));
    }

    [Fact]
    public void ClampToMonitors_WithNoMonitors_Throws()
    {
        Assert.Throws<ArgumentException>(
            () => ScreenshotCaptureGeometry.ClampToMonitors(new PhysicalRect(0, 0, 10, 10), []));
    }

    [Fact]
    public void LocalRectFor_ConvertsTheMonitorPartIntoThatWindowsOwnDips()
    {
        // The drag covers (1920,100)-(2040,200): 80 physical pixels on the primary, 120 on the
        // secondary. Each window draws its own piece in its own DIPs, so the same physical pixels
        // are 80 DIPs wide on the 100 % monitor and 80 DIPs wide on the 150 % one.
        var selection = new PhysicalRect(1840, 100, 200, 100);

        Assert.Equal(new LogicalRect(1840, 100, 80, 100), ScreenshotCaptureGeometry.LocalRectFor(selection, Primary));

        var onSecondary = ScreenshotCaptureGeometry.LocalRectFor(selection, Secondary);
        Assert.NotNull(onSecondary);
        // Assert.NotNull does not unwrap the nullable struct, so the value is taken explicitly.
        var piece = onSecondary.Value;
        Assert.Equal(0, piece.X, 3);
        Assert.Equal(100 / 1.5, piece.Y, 3);
        Assert.Equal(120 / 1.5, piece.Width, 3);
        Assert.Equal(100 / 1.5, piece.Height, 3);
    }

    [Fact]
    public void LocalRectFor_WhenTheSelectionMissesTheMonitor_IsEmpty()
    {
        Assert.Null(ScreenshotCaptureGeometry.LocalRectFor(new PhysicalRect(0, 0, 100, 100), Secondary));
        // Past both monitors: the desktop ends at x = 3840, so nothing is drawn here.
        Assert.Null(ScreenshotCaptureGeometry.LocalRectFor(new PhysicalRect(5000, 0, 10, 10), Primary));
    }

    [Fact]
    public void ClampToMonitors_DoesNotAskForPixelsNoMonitorShows()
    {
        // The primary is 1080 tall and the secondary 1440, so the desktop's bounding box reaches
        // below the primary into space no monitor covers — which would copy as black.
        var monitors = new[]
        {
            new MonitorGeometry(new LogicalRect(0, 0, 1920, 1080), new PhysicalRect(0, 0, 1920, 1080), 1.0),
            new MonitorGeometry(new LogicalRect(1280, 0, 1280, 960), new PhysicalRect(1920, 0, 1920, 1440), 1.5),
        };

        var belowTheShorterMonitor = ScreenshotCaptureGeometry.ClampToMonitors(
            new PhysicalRect(100, 1000, 1400, 400), monitors);

        // Only the primary covers that range, so the capture stops at its bottom edge.
        Assert.Equal(new PhysicalRect(100, 1000, 1400, 80), belowTheShorterMonitor);

        // A selection that really does span both monitors keeps its full extent.
        var spanning = ScreenshotCaptureGeometry.ClampToMonitors(new PhysicalRect(1800, 100, 400, 100), monitors);
        Assert.Equal(new PhysicalRect(1800, 100, 400, 100), spanning);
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
        Assert.Equal(
            (int)Math.Round((10.3 + 100.4) * 1.25) - (int)Math.Round(10.3 * 1.25),
            upperPhysical.Width);
    }

    [Fact]
    public void ToPhysical_RejectsANonPositiveScale()
    {
        var x = Assert.Throws<ArgumentOutOfRangeException>(
            () => ScreenshotCaptureGeometry.ToPhysical(new LogicalRect(0, 0, 10, 10), 0, 1));
        var y = Assert.Throws<ArgumentOutOfRangeException>(
            () => ScreenshotCaptureGeometry.ToPhysical(new LogicalRect(0, 0, 10, 10), 1, -1));

        Assert.Equal("scaleX", x.ParamName);
        Assert.Equal("scaleY", y.ParamName);
    }
}
