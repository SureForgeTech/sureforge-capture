using BugNarrator.Windows.Services.Capture;
using System.Collections.Generic;
using System.Windows;

namespace BugNarrator.Windows.Capture;

/// <summary>
/// Runs the one-window-per-monitor selection overlay (#1192): one window per monitor, all sharing
/// a <see cref="ScreenshotSelectionSession"/> so a drag crosses monitor boundaries and the final
/// selection is the pieces' bounding rectangle in physical virtual-screen coordinates.
/// </summary>
public sealed class WpfScreenshotSelectionOverlayService : IScreenshotSelectionOverlayService
{
    public Task<ScreenshotSelectionResult> SelectRegionAsync(CancellationToken cancellationToken = default)
    {
        return Application.Current.Dispatcher.InvokeAsync(() =>
        {
            var monitors = ScreenMonitorGeometry.Enumerate();
            var session = new ScreenshotSelectionSession(monitors);
            var windows = new List<ScreenshotSelectionOverlayWindow>();
            foreach (var monitor in monitors)
            {
                windows.Add(new ScreenshotSelectionOverlayWindow(monitor, session));
            }

            using var registration = cancellationToken.Register(() =>
            {
                Application.Current.Dispatcher.BeginInvoke(() => session.Cancel());
            });

            // The first window is the modal one; the rest ride along and all close together when
            // the session completes or cancels.
            for (var index = 1; index < windows.Count; index++)
            {
                windows[index].Show();
            }

            windows[0].ShowDialog();
            return session.SelectionResult;
        }).Task;
    }
}
