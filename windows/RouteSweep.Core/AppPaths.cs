namespace RouteSweep.Core;

public static class AppPaths
{
    public static string SupportDirectory
    {
        get
        {
            var baseDir = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
            if (string.IsNullOrWhiteSpace(baseDir))
                baseDir = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            var dir = Path.Combine(baseDir, "RouteSweep");
            Directory.CreateDirectory(dir);
            return dir;
        }
    }

    public static string LocalAppDataDirectory
    {
        get
        {
            var baseDir = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            if (string.IsNullOrWhiteSpace(baseDir))
                baseDir = SupportDirectory;
            var dir = Path.Combine(baseDir, "RouteSweep");
            Directory.CreateDirectory(dir);
            return dir;
        }
    }

    public static string CachedWindscribeLocations => Path.Combine(SupportDirectory, "locations.json");
    public static string CachedSurfsharkLocations => Path.Combine(SupportDirectory, "surfshark_clusters.json");
    public static string CachedExpressRegions => Path.Combine(SupportDirectory, "expressvpn_regions.txt");
    public static string HistoryFile => Path.Combine(SupportDirectory, "history.json");

    public static string LogDirectory
    {
        get
        {
            var docs = Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments);
            if (string.IsNullOrWhiteSpace(docs))
                docs = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            return Path.Combine(docs, "RouteSweep");
        }
    }

    public static string LogFile => Path.Combine(LogDirectory, "route-log.md");
}
