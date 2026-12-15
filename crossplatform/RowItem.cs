using System.ComponentModel;
using Avalonia.Controls;

namespace SunoForge;

public class RowItem : INotifyPropertyChanged
{
    public string Audio { get; init; } = "";
    public SunoMeta? Meta { get; set; }
    public string Status { get; set; } = "en attente";

    public string FileName => System.IO.Path.GetFileName(Audio);
    public string Title => Meta == null ? "—" : $"{Meta.Artist} — {Meta.Title}";
    public string MetaMark => Meta != null ? "✓" : "—";
    public string CoverMark => Meta != null && Meta.CoverUrls.Count > 0 ? "✓" : "—";

    public event PropertyChangedEventHandler? PropertyChanged;
    public void Refresh()
    {
        foreach (var p in new[] { nameof(Title), nameof(MetaMark), nameof(CoverMark), nameof(Status) })
            PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(p));
    }
}
