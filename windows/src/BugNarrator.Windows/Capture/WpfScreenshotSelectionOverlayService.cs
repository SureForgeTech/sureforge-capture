using BugNarrator.Core.Workflow;
using BugNarrator.Windows.Services.Capture;
using System.Collections.Generic;
using System.Windows;

namespace BugNarrator.Windows.Capture;

/// <summary>
/// Runs the one-window-per-monitor selection overlay (#1192, #1133): one window per monitor, all
/// sharing a <see cref="ScreenshotSelectionSession"/> so a drag crosses monitor boundaries and the
/// selection is the drag's bounding rectangle in physical virtual-screen coordinates.
///
/// The windows are shown without a modal dialog. <c>ShowDialog()</c> disables every other window on
/// the thread — the other overlays included — so a drag could only ever start on the first monitor;
/// the session's <see cref="ScreenshotSelectionSession.Finished"/> event ends the call instead.
/// </summary>
public sealed class WpfScreenshotSelectionOverlayService : IScreenshotSelectionOverlayService
{
    private int selecting;

    public Task<ScreenshotSelectionResult> SelectRegionAsync(CancellationToken cancellationToken = default)
    {
        if (Interlocked.CompareExchange(ref selecting, 1, 0) != 0)
        {
            // One overlay at a time: a second request while one is open is a cancel, not a second
            // set of windows over the first.
            return Task.FromResult(new ScreenshotSelectionResult(ScreenshotSelectionStatus.Cancelled, Selection: null));
        }

        var completion = new TaskCompletionSource<ScreenshotSelectionResult>(
            TaskCreationOptions.RunContinuationsAsynchronously);
        Application.Current.Dispatcher.InvokeAsync(() =>
        {
            try
            {
                var monitors = ScreenMonitorGeometry.Enumerate();
                var session = new ScreenshotSelectionSession(monitors);
                var windows = new List<ScreenshotSelectionOverlayWindow>();
                foreach (var monitor in monitors)
                {
                    windows.Add(new ScreenshotSelectionOverlayWindow(monitor, session));
                }

                // Subscribe before the cancellation registration: an already-cancelled token fires
                // the registration inline, and the call must still be completed.
                CancellationTokenRegistration registration = default;
                session.Finished += result =>
                {
                    registration.Dispose();
                    Interlocked.Exchange(ref selecting, 0);
                    completion.TrySetResult(result);
                };
                registration = cancellationToken.Register(() =>
                    Application.Current.Dispatcher.BeginInvoke(() => session.Cancel()));

                foreach (var window in windows)
                {
                    window.Show();
                }
            }
            catch (Exception exception)
            {
                Interlocked.Exchange(ref selecting, 0);
                completion.TrySetException(exception);
            }
        });

        return completion.Task;
    }
}
