using BugNarrator.Core.Workflow;
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

namespace BugNarrator.Windows.Capture;

/// <summary>
/// The monitor list the one-window-per-monitor overlay lays itself on (#1192, #1133).
///
/// Under PerMonitorV2 the physical bounds from EnumDisplayMonitors are authoritative and every
/// monitor reports its own DPI (GetDpiForMonitor). The logical bounds are where the overlay window
/// is placed, in WPF's own 96-DPI space — the physical bounds divided by that monitor's scale — and
/// the drag itself is measured in physical pixels, never through those bounds.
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
                monitors.Add(new MonitorGeometry(PlacementFor(physical, scale), physical, scale));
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
    /// Where this monitor's overlay window is placed, in WPF's 96-DPI space: the physical bounds
    /// divided by that monitor's scale, which is the space WPF itself builds monitor rectangles in
    /// before it converts the requested point back with the window's own scale (#1133).
    ///
    /// With mixed scales two monitors' 96-DPI rectangles overlap, so the point alone is not enough
    /// to decide which monitor owns the window: the overlay therefore pins the device rectangle
    /// with SetWindowPos once the handle exists (ScreenshotSelectionOverlayWindow).
    /// </summary>
    internal static LogicalRect PlacementFor(PhysicalRect physical, double scale) =>
        new(physical.X / scale, physical.Y / scale, physical.Width / scale, physical.Height / scale);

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
