using AddinLoader.Core;
using Xunit;

namespace AddinLoader.Tests
{
    public sealed class StartupFallbackTests
    {
        [Theory]
        [InlineData(1, 1, 0, false, true)]   // the only application failed
        [InlineData(2, 3, 0, false, true)]   // every application failed
        [InlineData(1, 0, 0, true, true)]    // the applications' types failed to load
        [InlineData(1, 2, 1, false, false)]  // partial success counts as success
        [InlineData(1, 1, 1, true, false)]   // started, even though some other type failed to load
        [InlineData(0, 1, 0, false, false)]  // first load, or nothing was running before: as before
        [InlineData(1, 0, 0, false, false)]  // the new build has no applications
        public void Falls_back_only_when_no_application_of_the_new_build_started(
            int previouslyRunning, int newTypes, int newStarted, bool typesFailedToLoad, bool expected)
        {
            Assert.Equal(expected, StartupFallback.ShouldFallBack(previouslyRunning, newTypes, newStarted, typesFailedToLoad));
        }

        [Fact]
        public void A_failed_build_is_skipped_until_a_newer_build_or_a_successful_load()
        {
            var fallback = new StartupFallback();
            Assert.False(fallback.HasFailed("100"));

            fallback.Remember("100");
            Assert.True(fallback.HasFailed("100"));
            Assert.False(fallback.HasFailed("200")); // a newer build is reloaded again
            Assert.False(fallback.HasFailed(null));

            fallback.Forget();
            Assert.False(fallback.HasFailed("100"));
            Assert.Null(fallback.FailedStamp);
        }

        [Theory]
        [InlineData("100", true, "100", false, false)] // what runs is the newest build
        [InlineData("200", true, "100", false, true)]  // a new build
        [InlineData("100", true, "100", true, true)]   // the last load failed: retry
        [InlineData("100", false, null, false, true)]  // not loaded yet
        public void Automatic_reload_loads_builds_that_are_not_running(string stamp, bool loaded, string loadedStamp, bool hasError, bool expected)
        {
            Assert.Equal(expected, new StartupFallback().ShouldAutoReload(stamp, loaded, loadedStamp, hasError));
        }

        [Fact]
        public void Automatic_reload_skips_the_build_that_failed_to_start()
        {
            var fallback = new StartupFallback();
            fallback.Remember("200");

            // After the fallback the previous build "100" runs again with an error set.
            Assert.False(fallback.ShouldAutoReload("200", loaded: true, loadedStamp: "100", hasError: true));
            Assert.True(fallback.ShouldAutoReload("300", loaded: true, loadedStamp: "100", hasError: true));
        }

        [Fact]
        public void The_error_names_the_failed_and_the_running_build()
        {
            var running = StartupFallback.Describe(5, 4, previousRestarted: true);
            Assert.Contains("r5 failed to start", running);
            Assert.Contains("r4 is running again", running);

            var nothing = StartupFallback.Describe(5, 4, previousRestarted: false);
            Assert.Contains("r5 failed to start", nothing);
            Assert.DoesNotContain("running again", nothing);
            Assert.Contains("r4", nothing);
        }
    }
}
