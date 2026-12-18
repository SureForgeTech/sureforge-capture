using BugNarrator.Core.Workflow;
using BugNarrator.Windows.Services.Capture;
using System;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Shapes;

namespace BugNarrator.Windows.Capture;

/// <summary>
/// One overlay window per monitor (#1192, #1133).
///
/// Each window covers exactly its monitor: WPF places it from the monitor's 96-DPI rectangle and
/// <see cref="OnSourceInitialized"/> pins the device rectangle, because under mixed scales two
/// monitors' 96-DPI rectangles overlap and the first one EnumDisplayMonitors returns would claim
/// the window. The drag is reported in physical pixels (<see cref="CursorPoint"/>), so a drag can
/// cross monitor boundaries without any window knowing its neighbours' scales, and each window
/// draws its own piece of the shared selection in its own DIPs.
/// </summary>
internal sealed class ScreenshotSelectionOverlayWindow : Window
{
    private readonly MonitorGeometry monitor;
    private readonly ScreenshotSelectionSession session;
    private readonly Canvas canvas;
    private readonly TextBlock hintText;
    private readonly Rectangle selectionRectangle;

    private PhysicalPoint dragStartPhysical;
    private bool isDragging;

    internal ScreenshotSelectionOverlayWindow(MonitorGeometry monitor, ScreenshotSelectionSession session)
    {
        this.monitor = monitor;
        this.session = session;

        // One window per monitor. The placement is WPF's 96-DPI rectangle for this monitor — the
        // physical bounds divided by its scale — and the device rectangle is pinned once the
        // handle exists, because that rectangle overlaps its neighbours under mixed scales.
        var placement = monitor.LogicalBounds;
        WindowStartupLocation = WindowStartupLocation.Manual;
        Left = placement.X;
        Top = placement.Y;
        Width = placement.Width;
        Height = placement.Height;
        WindowStyle = WindowStyle.None;
        ResizeMode = ResizeMode.NoResize;
        ShowInTaskbar = false;
        Topmost = true;
        AllowsTransparency = true;
        Background = Brushes.Transparent;
        Cursor = Cursors.Cross;
        Focusable = true;

        selectionRectangle = new Rectangle
        {
            Stroke = Brushes.White,
            StrokeThickness = 2,
            Fill = new SolidColorBrush(Color.FromArgb(50, 255, 255, 255)),
            Visibility = Visibility.Collapsed,
        };

        hintText = new TextBlock
        {
            Margin = new Thickness(20),
            Padding = new Thickness(10, 6, 10, 6),
            Background = new SolidColorBrush(Color.FromArgb(175, 20, 20, 20)),
            Foreground = Brushes.White,
            Text = "Drag to capture a region • Esc to cancel",
        };

        canvas = new Canvas
        {
            Background = new SolidColorBrush(Color.FromArgb(100, 0, 0, 0)),
        };
        canvas.Children.Add(selectionRectangle);
        canvas.Children.Add(hintText);

        Content = canvas;

        Loaded += (_, _) =>
        {
            Activate();
            Focus();
            Keyboard.Focus(this);
        };

        MouseLeftButtonDown += OnMouseLeftButtonDown;
        MouseMove += OnMouseMove;
        MouseLeftButtonUp += OnMouseLeftButtonUp;
        KeyDown += OnKeyDown;
        Closed += (_, _) => session.Cancel();

        session.Register(this);
    }

    internal MonitorGeometry Monitor => monitor;

    internal void CloseFromSession()
    {
        if (IsVisible)
        {
            Close();
        }
    }

    /// <summary>
    /// Pins the device rectangle to the monitor's physical bounds once the window has a handle.
    /// WPF has already chosen a position from the 96-DPI point it was given; SetWindowPos removes
    /// that guess, which matters because two monitors' 96-DPI rectangles overlap under mixed scales.
    /// </summary>
    protected override void OnSourceInitialized(EventArgs e)
    {
        base.OnSourceInitialized(e);
        ApplyPhysicalBounds();
        // Window has no WndProc to override, so the DPI message is hooked on the source instead.
        HwndSource.FromHwnd(new WindowInteropHelper(this).Handle)?.AddHook(WindowMessageHook);
    }

    private IntPtr WindowMessageHook(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (msg == WmDpiChanged)
        {
            // Moving onto a monitor with a different scale makes WPF resize the window to its own
            // suggestion; re-assert the monitor's physical bounds once the message is processed.
            Dispatcher.BeginInvoke(new Action(ApplyPhysicalBounds));
        }

        return IntPtr.Zero;
    }

    private void ApplyPhysicalBounds()
    {
        var handle = new WindowInteropHelper(this).Handle;
        if (handle == IntPtr.Zero)
        {
            return;
        }

        var bounds = monitor.PhysicalBounds;
        SetWindowPos(handle, IntPtr.Zero, bounds.X, bounds.Y, bounds.Width, bounds.Height,
            SwpNoZOrder | SwpNoActivate | SwpNoOwnerZOrder);
    }

    /// <summary>
    /// The cursor in physical screen pixels, whichever window the drag started in, or null when the
    /// read fails. A failure must never become a point: the callers treat it as "no drag" rather
    /// than as a selection toward the desktop's origin.
    /// </summary>
    private static PhysicalPoint? CursorPoint() =>
        GetCursorPos(out var point) ? new PhysicalPoint(point.X, point.Y) : null;

    private const int WmDpiChanged = 0x02E0;
    private const uint SwpNoZOrder = 0x0004;
    private const uint SwpNoActivate = 0x0010;
    private const uint SwpNoOwnerZOrder = 0x0200;

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int x, int y, int cx, int cy, uint uFlags);

    [DllImport("user32.dll")]
    private static extern bool GetCursorPos(out POINT lpPoint);

    [StructLayout(LayoutKind.Sequential)]
    private struct POINT
    {
        public int X;
        public int Y;
    }

    /// <summary>
    /// Draws this monitor's piece of the shared selection: the physical rectangle converted into
    /// this window's own DIPs and clipped to it, or nothing when the selection misses this monitor.
    /// </summary>
    internal void RedrawSelection()
    {
        if (!session.IsDragging ||
            session.CurrentSelection is not { } selection ||
            ScreenshotCaptureGeometry.LocalRectFor(selection, monitor) is not { } local)
        {
            selectionRectangle.Visibility = Visibility.Collapsed;
            return;
        }

        selectionRectangle.Visibility = Visibility.Visible;
        Canvas.SetLeft(selectionRectangle, local.X);
        Canvas.SetTop(selectionRectangle, local.Y);
        selectionRectangle.Width = local.Width;
        selectionRectangle.Height = local.Height;
    }

    private void OnKeyDown(object sender, KeyEventArgs eventArgs)
    {
        if (eventArgs.Key == Key.Escape)
        {
            session.Cancel();
        }
    }

    private void OnMouseLeftButtonDown(object sender, MouseButtonEventArgs eventArgs)
    {
        if (CursorPoint() is not { } start)
        {
            return;
        }

        isDragging = true;
        dragStartPhysical = start;
        session.BeginDrag(dragStartPhysical);
        Mouse.Capture(this);
    }

    private void OnMouseMove(object sender, MouseEventArgs eventArgs)
    {
        if (!isDragging)
        {
            return;
        }

        if (CursorPoint() is { } point)
        {
            session.UpdateDrag(point);
        }
    }

    private void OnMouseLeftButtonUp(object sender, MouseButtonEventArgs eventArgs)
    {
        if (!isDragging)
        {
            return;
        }

        isDragging = false;
        Mouse.Capture(null);
        if (CursorPoint() is not { } end)
        {
            // The cursor could not be read: cancel rather than select toward the origin.
            session.Cancel();
            return;
        }

        session.CompleteDrag(dragStartPhysical, end);
    }

}
