using BugNarrator.Core.Workflow;
using BugNarrator.Windows.Services.Capture;
using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Shapes;

namespace BugNarrator.Windows.Capture;

/// <summary>
/// One overlay window per monitor (#1192, committee design b).
///
/// Each window covers exactly its monitor's DIP space and measures its mouse points against the
/// shared logical space through the <see cref="ScreenshotSelectionSession"/> every window shares,
/// so one drag crosses monitor boundaries without any window knowing its neighbours' scales. The
/// monitor's scale comes from the enumeration (GetDpiForMonitor); a window handed a monitor
/// without one falls back to its own measured DPI (VisualTreeHelper.GetDpi), which is the same
/// number once PerMonitorV2 has placed it.
/// </summary>
internal sealed class ScreenshotSelectionOverlayWindow : Window
{
    private readonly MonitorGeometry monitor;
    private readonly ScreenshotSelectionSession session;
    private readonly Canvas canvas;
    private readonly TextBlock hintText;
    private readonly Rectangle selectionRectangle;

    private ScreenshotSelectionSession.LogicalPoint dragStartLogical;
    private bool isDragging;

    internal ScreenshotSelectionOverlayWindow(MonitorGeometry monitor, ScreenshotSelectionSession session)
    {
        this.monitor = monitor.Scale > 0
            ? monitor
            : new MonitorGeometry(
                monitor.LogicalBounds,
                monitor.PhysicalBounds,
                VisualTreeHelper.GetDpi(this).PixelsPerDip);
        this.session = session;

        // One window per monitor: it covers exactly that monitor's DIP space.
        var bounds = this.monitor.LogicalBounds;
        Left = bounds.X;
        Top = bounds.Y;
        Width = bounds.Width;
        Height = bounds.Height;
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

        session.Register(this);
    }

    internal MonitorGeometry Monitor => monitor;

    /// <summary>This window's own DIP scale, as WPF measures it once placed.</summary>
    internal double DpiScale => VisualTreeHelper.GetDpi(this).PixelsPerDip;

    /// <summary>Asks the shared session to cancel; every window's Esc and the service's cancellation land here.</summary>
    public void CancelSelection() => session.Cancel();

    internal void CloseFromSession()
    {
        if (IsVisible)
        {
            Close();
        }
    }

    /// <summary>
    /// Draws this monitor's piece of the shared drag: the selection rectangle clipped to this
    /// window's bounds, in this window's own coordinates.
    /// </summary>
    internal void RedrawSelection()
    {
        var bounds = monitor.LogicalBounds;
        if (!session.IsDragging || session.CurrentSelection is not { } selection)
        {
            selectionRectangle.Visibility = Visibility.Collapsed;
            return;
        }

        var left = Math.Max(selection.X, bounds.X);
        var top = Math.Max(selection.Y, bounds.Y);
        var right = Math.Min(selection.X + selection.Width, bounds.X + bounds.Width);
        var bottom = Math.Min(selection.Y + selection.Height, bounds.Y + bounds.Height);
        if (right <= left || bottom <= top)
        {
            selectionRectangle.Visibility = Visibility.Collapsed;
            return;
        }

        selectionRectangle.Visibility = Visibility.Visible;
        Canvas.SetLeft(selectionRectangle, left - bounds.X);
        Canvas.SetTop(selectionRectangle, top - bounds.Y);
        selectionRectangle.Width = right - left;
        selectionRectangle.Height = bottom - top;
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
        isDragging = true;
        dragStartLogical = LogicalPointFor(eventArgs.GetPosition(canvas));
        session.BeginDrag(dragStartLogical);
        Mouse.Capture(this);
    }

    private void OnMouseMove(object sender, MouseEventArgs eventArgs)
    {
        if (!isDragging)
        {
            return;
        }

        session.UpdateDrag(LogicalPointFor(eventArgs.GetPosition(canvas)));
    }

    private void OnMouseLeftButtonUp(object sender, MouseButtonEventArgs eventArgs)
    {
        if (!isDragging)
        {
            return;
        }

        isDragging = false;
        Mouse.Capture(null);
        session.CompleteDrag(dragStartLogical, LogicalPointFor(eventArgs.GetPosition(canvas)));
    }

    /// <summary>
    /// A point in this window's own DIPs becomes a point in the shared logical space: this
    /// monitor's logical origin plus the point. That translation is the whole mapping — each
    /// window's DIP space is its monitor's own DPI space under PerMonitorV2.
    /// </summary>
    private ScreenshotSelectionSession.LogicalPoint LogicalPointFor(Point local)
    {
        var bounds = monitor.LogicalBounds;
        return new ScreenshotSelectionSession.LogicalPoint(bounds.X + local.X, bounds.Y + local.Y);
    }
}
