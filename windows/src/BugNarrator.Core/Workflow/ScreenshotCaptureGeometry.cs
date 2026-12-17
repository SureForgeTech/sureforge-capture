namespace BugNarrator.Core.Workflow;

/// <summary>A rectangle in WPF device-independent pixels (DIPs).</summary>
public readonly record struct LogicalRect(double X, double Y, double Width, double Height);

/// <summary>A rectangle in physical screen pixels — what GDI CopyFromScreen and the saved PNG use.</summary>
public readonly record struct PhysicalRect(int X, int Y, int Width, int Height);

/// <summary>A point in physical screen pixels — what GetCursorPos reports.</summary>
public readonly record struct PhysicalPoint(int X, int Y);

/// <summary>
/// One monitor: where its overlay window is placed in WPF's 96-DPI space (<see cref="LogicalBounds"/>),
/// its physical bounds in the virtual screen (EnumDisplayMonitors), and its native scale. Under
/// PerMonitorV2 the physical bounds are authoritative and each monitor has its own scale (#1186).
///
/// The two rectangles are deliberately different spaces: WPF places a window from 96-DPI units,
/// while the capture and the saved PNG are physical pixels (#1133).
/// </summary>
public readonly record struct MonitorGeometry(LogicalRect LogicalBounds, PhysicalRect PhysicalBounds, double Scale)
{
    /// <summary>A monitor at 100 %: physical bounds equal the logical ones. Keeps the #1187 call sites unchanged.</summary>
    public MonitorGeometry(LogicalRect logicalBounds)
        : this(logicalBounds, ScreenshotCaptureGeometry.ToPhysical(logicalBounds, 1, 1), 1)
    {
    }

    /// <summary>A monitor whose physical bounds are its logical bounds at <paramref name="scale"/>.</summary>
    public static MonitorGeometry FromLogical(LogicalRect logicalBounds, double scale) =>
        new(logicalBounds, ScreenshotCaptureGeometry.ToPhysical(logicalBounds, scale, scale), scale);
}

/// <summary>
/// The pure geometry behind the screenshot overlay (#1134, #1192, #1133).
///
/// The drag is measured in physical screen pixels end to end: the cursor position is physical, the
/// selection the capture service receives is that rectangle reduced to the parts that land on a
/// monitor, and each overlay window draws it in its own DIPs through <see cref="LocalRectFor"/>.
/// Nothing maps through
/// a shared logical frame — that is what made a cross-monitor drag land on the wrong pixels, because
/// the same physical point had a different logical coordinate depending on which window measured it.
/// </summary>
public static class ScreenshotCaptureGeometry
{
    /// <summary>
    /// Converts a logical selection to physical pixels. Both edges are scaled and rounded, and the
    /// size is the difference, so adjacent regions tile without a one-pixel gap or overlap even for
    /// fractional mouse coordinates. A 100 × 60 DIP region at 1.25 is 125 × 75 pixels.
    /// </summary>
    public static PhysicalRect ToPhysical(LogicalRect logical, double scaleX, double scaleY)
    {
        if (scaleX <= 0)
        {
            throw new ArgumentOutOfRangeException(nameof(scaleX), "Scale factors must be positive.");
        }

        if (scaleY <= 0)
        {
            throw new ArgumentOutOfRangeException(nameof(scaleY), "Scale factors must be positive.");
        }

        var left = (int)Math.Round(logical.X * scaleX);
        var top = (int)Math.Round(logical.Y * scaleY);
        var right = (int)Math.Round((logical.X + logical.Width) * scaleX);
        var bottom = (int)Math.Round((logical.Y + logical.Height) * scaleY);
        return new PhysicalRect(left, top, right - left, bottom - top);
    }

    /// <summary>The overlay's bounds: the union of every monitor's logical bounds (SystemParameters.VirtualScreen*).</summary>
    public static LogicalRect VirtualScreen(IReadOnlyList<MonitorGeometry> monitors)
    {
        if (monitors.Count == 0)
        {
            throw new ArgumentException("At least one monitor is required.", nameof(monitors));
        }

        var left = monitors.Min(monitor => monitor.LogicalBounds.X);
        var top = monitors.Min(monitor => monitor.LogicalBounds.Y);
        var right = monitors.Max(monitor => monitor.LogicalBounds.X + monitor.LogicalBounds.Width);
        var bottom = monitors.Max(monitor => monitor.LogicalBounds.Y + monitor.LogicalBounds.Height);
        return new LogicalRect(left, top, right - left, bottom - top);
    }

    /// <summary>The bounding rectangle of a drag between two physical points.</summary>
    public static PhysicalRect SelectionBetween(PhysicalPoint start, PhysicalPoint end) =>
        new(
            Math.Min(start.X, end.X),
            Math.Min(start.Y, end.Y),
            Math.Abs(end.X - start.X),
            Math.Abs(end.Y - start.Y));

    /// <summary>
    /// The selection reduced to the bounding box of the parts that land on a monitor. Clamping to
    /// the desktop's bounding box alone would ask the capture service for pixels no monitor shows —
    /// the space below a shorter neighbour copies as black — so each monitor's overlap is taken
    /// first and only the parts' bounding box is returned. Empty when the selection misses every
    /// monitor, which the caller treats as a cancel.
    /// </summary>
    public static PhysicalRect ClampToMonitors(PhysicalRect selection, IReadOnlyList<MonitorGeometry> monitors)
    {
        if (monitors.Count == 0)
        {
            throw new ArgumentException("At least one monitor is required.", nameof(monitors));
        }

        var parts = new List<PhysicalRect>();
        foreach (var monitor in monitors)
        {
            var bounds = monitor.PhysicalBounds;
            var left = Math.Max(selection.X, bounds.X);
            var top = Math.Max(selection.Y, bounds.Y);
            var right = Math.Min(selection.X + selection.Width, bounds.X + bounds.Width);
            var bottom = Math.Min(selection.Y + selection.Height, bounds.Y + bounds.Height);
            if (right > left && bottom > top)
            {
                parts.Add(new PhysicalRect(left, top, right - left, bottom - top));
            }
        }

        if (parts.Count == 0)
        {
            return new PhysicalRect(0, 0, 0, 0);
        }

        return new PhysicalRect(
            parts.Min(part => part.X),
            parts.Min(part => part.Y),
            parts.Max(part => part.X + part.Width) - parts.Min(part => part.X),
            parts.Max(part => part.Y + part.Height) - parts.Min(part => part.Y));
    }

    /// <summary>
    /// The part of a physical selection that falls on one monitor, in that window's own DIPs — what
    /// the window draws on its canvas. Empty (null) when the selection misses the monitor, so a
    /// window never draws a rectangle it does not own.
    /// </summary>
    public static LogicalRect? LocalRectFor(PhysicalRect selection, MonitorGeometry monitor)
    {
        var bounds = monitor.PhysicalBounds;
        var left = Math.Max(selection.X, bounds.X);
        var top = Math.Max(selection.Y, bounds.Y);
        var right = Math.Min(selection.X + selection.Width, bounds.X + bounds.Width);
        var bottom = Math.Min(selection.Y + selection.Height, bounds.Y + bounds.Height);
        if (right <= left || bottom <= top)
        {
            return null;
        }

        var scale = monitor.Scale;
        return new LogicalRect(
            (left - bounds.X) / scale,
            (top - bounds.Y) / scale,
            (right - left) / scale,
            (bottom - top) / scale);
    }
}
