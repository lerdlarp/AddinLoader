using System;

namespace AddinLoader.Core
{
    /// <summary>
    /// Decides when a reload goes back to the previous build because none of the new build's
    /// applications started, and remembers that build so automatic reloads skip it until a newer
    /// build arrives (a failing <c>OnStartup</c> fails the same way every time).
    /// </summary>
    public sealed class StartupFallback
    {
        /// <summary>Stamp of the build output whose applications failed to start, or null.</summary>
        public string FailedStamp { get; private set; }

        /// <summary>
        /// True when the previous build should be started again: it had applications running, and none
        /// of the new build's applications started, either because the new build has some and they all
        /// failed, or because its types failed to load. Some started counts as success.
        /// </summary>
        public static bool ShouldFallBack(int previouslyRunning, int newApplicationTypes, int newStarted, bool newTypesFailedToLoad)
            => previouslyRunning > 0 && newStarted == 0 && (newApplicationTypes > 0 || newTypesFailedToLoad);

        /// <summary>The error shown for the entry after falling back.</summary>
        public static string Describe(int failedGeneration, int previousGeneration, bool previousRestarted)
            => previousRestarted
                ? $"The new build r{failedGeneration} failed to start (no application started); r{previousGeneration} is running again."
                : $"The new build r{failedGeneration} failed to start (no application started), and starting r{previousGeneration} again failed too.";

        public void Remember(string stamp) => FailedStamp = stamp;

        /// <summary>Called after a build loaded and started normally.</summary>
        public void Forget() => FailedStamp = null;

        /// <summary>True when the build output with this stamp already failed to start.</summary>
        public bool HasFailed(string stamp) => FailedStamp != null && string.Equals(FailedStamp, stamp, StringComparison.Ordinal);

        /// <summary>
        /// True when an automatic reload should load the build output with this stamp: it isn't what
        /// runs (or the last load failed), and it isn't the build that already failed to start.
        /// </summary>
        public bool ShouldAutoReload(string stamp, bool loaded, string loadedStamp, bool hasError)
        {
            var upToDate = loaded && string.Equals(stamp, loadedStamp, StringComparison.Ordinal) && !hasError;
            return !upToDate && !HasFailed(stamp);
        }
    }
}
