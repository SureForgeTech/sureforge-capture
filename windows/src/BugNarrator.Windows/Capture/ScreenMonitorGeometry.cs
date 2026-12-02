using BugNarrator.Core.Workflow;
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

namespace BugNarrator.Windows.Capture;

/// <summary>
/// The monitor list the one-window-per-monitor overlay lays itself on (#1192).
///
/// Under PerMonitorV2 the physical bounds from EnumDisplayMonitors are authoritative and every
/// monitor reports its own DPI (GetDpiForMonitor). The logical bounds — the DIP space each overlay
/// window measures drags in — are the physical bounds divided by that monitor's own scale, so a
/// window's local DIPs map 1:1 onto the shared logical space the geometry contract clips in, and
/// the physical bounds are what <see cref="ScreenshotCaptureGeometry.ToPhysicalPerMonitor"/> places
/// the native-pixel pieces at.
/// </summary>
public static class ScreenMonitorGeometry
{
    private const double DipPerInch = 96.0;

    /// <summary>Enumerates the desktop's monitors in a stable top-to-bottom, left-to-right order.</summary>
    public static IReadOnlyList<MonitorGeometry> Enumerate()
    {
        var monitors = new List<MonitorGeometry>();
        MonitorEnumProc callback = (IntPtr monitorHandle, IntPtr deviceContext, ref RECT nativeRect, IntPtr data) =>
        {
            var info = new MONITORINFO { cbSize = Marshal.SizeOf<MONITORINFO>() };
            if (GetMonitorInfo(monitorHandle, ref info))
            {
                var physical = new PhysicalRect(
                    info.rcMonitor.left,
                    info.rcMonitor.top,
                    info.rcMonitor.right - info.rcMonitor.left,
                    info.rcMonitor.bottom - info.rcMonitor.top);
                var scale = ScaleFor(monitorHandle);
                monitors.Add(new MonitorGeometry(LogicalBoundsFor(physical, scale), physical, scale));
            }

            return true;
        };

        EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, callback, IntPtr.Zero);
        if (monitors.Count == 0)
        {
            // One monitor at the system scale is the honest fallback: a desktop the API refuses
            // to describe is still a desktop the user can drag on.
            var width = GetSystemMetrics(SM_CXSCREEN);
            var height = GetSystemMetrics(SM_CYSCREEN);
            monitors.Add(new MonitorGeometry(
                new LogicalRect(0, 0, width, height),
                new PhysicalRect(0, 0, width, height),
                1.0));
        }

        monitors.Sort((left, right) =>
        {
            var byTop = left.PhysicalBounds.Y.CompareTo(right.PhysicalBounds.Y);
            return byTop != 0 ? byTop : left.PhysicalBounds.X.CompareTo(right.PhysicalBounds.X);
        });
        return monitors;
    }

    /// <summary>
    /// The window's DIP space for a monitor, in the shared logical frame the overlay measures
    /// drags in. The ORIGIN stays in the shared frame — the physical origin — so the monitors
    /// tile the shared space exactly; only the SIZE is converted to the monitor's own DIPs
    /// (physical ÷ its scale). Dividing the origin by the monitor's own scale would pull a
    /// scaled monitor's logical rectangle over its neighbour's and a drag would clip to both.
    /// </summary>
    internal static LogicalRect LogicalBoundsFor(PhysicalRect physical, double scale) =>
        new(physical.X, physical.Y, physical.Width / scale, physical.Height / scale);

    private static double ScaleFor(IntPtr monitorHandle)
    {
        if (GetDpiForMonitor(monitorHandle, MDT_EFFECTIVE_DPI, out var dpiX, out _) == 0 && dpiX > 0)
        {
            return dpiX / DipPerInch;
        }

        return 1.0;
    }

    private delegate bool MonitorEnumProc(IntPtr hMonitor, IntPtr hdc, ref RECT lprcMonitor, IntPtr dwData);

    [StructLayout(LayoutKind.Sequential)]
    private struct RECT
    {
        public int left;
        public int top;
        public int right;
        public int bottom;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct MONITORINFO
    {
        public int cbSize;
        public RECT rcMonitor;
        public RECT rcWork;
        public int dwFlags;
    }

    private const int MDT_EFFECTIVE_DPI = 0;
    private const int SM_CXSCREEN = 0;
    private const int SM_CYSCREEN = 1;

    [DllImport("user32.dll")]
    private static extern bool EnumDisplayMonitors(IntPtr hdc, IntPtr lprcClip, MonitorEnumProc lpfnEnum, IntPtr dwData);

    [DllImport("user32.dll", CharSet = CharSet.Auto)]
    private static extern bool GetMonitorInfo(IntPtr hMonitor, ref MONITORINFO lpmi);

    [DllImport("user32.dll")]
    private static extern int GetSystemMetrics(int nIndex);

    [DllImport("shcore.dll")]
    private static extern int GetDpiForMonitor(IntPtr hMonitor, int dpiType, out uint dpiX, out uint dpiY);
}
