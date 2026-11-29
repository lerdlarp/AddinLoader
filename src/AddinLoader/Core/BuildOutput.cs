using System;
using System.IO;
using System.Linq;
using System.Reflection;

namespace AddinLoader.Core
{
    /// <summary>
    /// Tells whether a build output folder is finished, so an automatic reload never picks up a
    /// half-written build (a file the compiler still has open, or a truncated main assembly).
    /// </summary>
    public static class BuildOutput
    {
        static readonly string[] WatchedExtensions = { ".dll", ".exe", ".pdb" };

        /// <summary>Returns null when the build can be loaded, otherwise why it can't be yet.</summary>
        public static string CheckReady(string mainAssemblyPath)
        {
            if (!File.Exists(mainAssemblyPath))
                return "the add-in assembly does not exist yet";

            var directory = Path.GetDirectoryName(Path.GetFullPath(mainAssemblyPath));
            string[] files;
            try
            {
                files = Directory.GetFiles(directory)
                    .Where(f => WatchedExtensions.Contains(Path.GetExtension(f), StringComparer.OrdinalIgnoreCase))
                    .ToArray();
            }
            catch (Exception ex) when (ex is IOException || ex is UnauthorizedAccessException)
            {
                return "the build output folder is being changed";
            }
            foreach (var file in files)
            {
                try
                {
                    // The compiler writes with exclusive access; a shared read fails until it is done.
                    using (new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.Read))
                    {
                    }
                }
                catch (FileNotFoundException)
                {
                    // Deleted while we looked (a clean step); a later change notification follows.
                }
                catch (IOException)
                {
                    return $"{Path.GetFileName(file)} is still being written";
                }
                catch (UnauthorizedAccessException)
                {
                    return $"{Path.GetFileName(file)} is still being written";
                }
            }

            try
            {
                AssemblyName.GetAssemblyName(mainAssemblyPath);
            }
            catch (BadImageFormatException)
            {
                return $"{Path.GetFileName(mainAssemblyPath)} is incomplete";
            }
            catch (IOException)
            {
                return $"{Path.GetFileName(mainAssemblyPath)} is still being written";
            }
            return null;
        }
    }

    /// <summary>
    /// Retry schedule for an automatic reload that could not run (build not finished) or failed.
    /// Retries a few times with growing delays, then gives up until the next build.
    /// </summary>
    public sealed class ReloadRetry
    {
        public static readonly TimeSpan[] Delays =
        {
            TimeSpan.FromSeconds(2), TimeSpan.FromSeconds(5), TimeSpan.FromSeconds(10), TimeSpan.FromSeconds(30),
        };

        DateTime? nextAttemptUtc;

        /// <summary>Retries scheduled since the last success or new build.</summary>
        public int Attempts { get; private set; }

        public bool IsScheduled => nextAttemptUtc.HasValue;

        /// <summary>True (once) when a scheduled retry is due.</summary>
        public bool TakeDue(DateTime nowUtc)
        {
            if (!nextAttemptUtc.HasValue || nowUtc < nextAttemptUtc.Value)
                return false;
            nextAttemptUtc = null;
            return true;
        }

        /// <summary>Schedules the next retry. Returns false when all retries are used up.</summary>
        public bool ScheduleNext(DateTime nowUtc)
        {
            if (Attempts >= Delays.Length)
            {
                nextAttemptUtc = null;
                return false;
            }
            nextAttemptUtc = nowUtc + Delays[Attempts];
            Attempts++;
            return true;
        }

        /// <summary>Forgets pending retries, after a successful load or when a new build arrives.</summary>
        public void Reset()
        {
            Attempts = 0;
            nextAttemptUtc = null;
        }
    }
}
