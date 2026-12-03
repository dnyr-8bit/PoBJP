// PoB-JP.exe : Python/PowerShell非使用のC#インストーラ
using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;
using System.Windows.Forms;
using Microsoft.Win32;

[assembly: AssemblyTitle("PoB日本語化")]
[assembly: AssemblyDescription("Path of Building 日本語化ツール")]
[assembly: AssemblyProduct("pob-jp-hook")]
[assembly: AssemblyCompany("dnyr")]
[assembly: AssemblyCopyright("Copyright (c) 2026 dnyr")]
[assembly: AssemblyVersion("1.2.0.0")]
[assembly: AssemblyFileVersion("1.2.0.0")]

public sealed class PatchManifest
{
    public int version { get; set; }
    public string marker { get; set; }
    public string backupSuffix { get; set; }
    public string[] copyFiles { get; set; }
    public string[] generatedFiles { get; set; }
    public string[] cleanupFiles { get; set; }
    public PatchDefinition[] patches { get; set; }
}

public sealed class PatchDefinition
{
    public string path { get; set; }
    public bool required { get; set; }
    public string label { get; set; }
    public string[] isPatchedIf { get; set; }
    public PatchOperation[] apply { get; set; }
    public PatchOperation[] unapply { get; set; }
}

public sealed class PatchOperation
{
    public string find { get; set; }
    public string replace { get; set; }
    public bool optional { get; set; }
}

public sealed class PayloadCatalogDocument
{
    public int version { get; set; }
    public PayloadCatalogEntry[] files { get; set; }
}

public sealed class PayloadCatalogEntry
{
    public string name { get; set; }
    public long size { get; set; }
    public string sha256 { get; set; }
}

static class PayloadCatalog
{
    const string CatalogResource = "payload.catalog";
    const long MaximumFileSize = 64L * 1024L * 1024L;
    static readonly Assembly CurrentAssembly = Assembly.GetExecutingAssembly();
    static readonly string PayloadRoot = ResolvePayloadRoot();
    static readonly Dictionary<string, PayloadCatalogEntry> Files = LoadCatalog();

    static string ResolvePayloadRoot()
    {
        string executableDirectory = Path.GetDirectoryName(Application.ExecutablePath);
        if (string.IsNullOrEmpty(executableDirectory))
            throw new InvalidDataException("インストーラの配置場所を確認できません");
        string root = Path.GetFullPath(Path.Combine(executableDirectory, "payload"));
        if (Directory.Exists(root) && (File.GetAttributes(root) & FileAttributes.ReparsePoint) != 0)
            throw new InvalidDataException("リンクされたpayloadフォルダは使用できません");
        return root;
    }

    static Dictionary<string, PayloadCatalogEntry> LoadCatalog()
    {
        PayloadCatalogDocument catalog;
        using (Stream stream = CurrentAssembly.GetManifestResourceStream(CatalogResource))
        {
            if (stream == null) throw new InvalidDataException("payload検証カタログがありません");
            using (var reader = new StreamReader(stream, new UTF8Encoding(false, true)))
                catalog = new JavaScriptSerializer().Deserialize<PayloadCatalogDocument>(reader.ReadToEnd());
        }
        if (catalog == null || catalog.version != 1 || catalog.files == null || catalog.files.Length == 0)
            throw new InvalidDataException("payload検証カタログの形式が不正です");

        var files = new Dictionary<string, PayloadCatalogEntry>(StringComparer.Ordinal);
        foreach (PayloadCatalogEntry entry in catalog.files)
        {
            if (entry == null || string.IsNullOrEmpty(entry.name) ||
                Path.GetFileName(entry.name) != entry.name || entry.name == "." || entry.name == ".." ||
                entry.size <= 0 || entry.size > MaximumFileSize ||
                string.IsNullOrEmpty(entry.sha256) ||
                !Regex.IsMatch(entry.sha256, "^[0-9a-f]{64}$", RegexOptions.CultureInvariant))
                throw new InvalidDataException("payload検証カタログに不正な項目があります");
            if (files.ContainsKey(entry.name))
                throw new InvalidDataException("payload検証カタログに重複があります: " + entry.name);
            files.Add(entry.name, entry);
        }
        return files;
    }

    public static IEnumerable<string> Names { get { return Files.Keys; } }

    public static bool Contains(string name)
    {
        return Files.ContainsKey(name);
    }

    static string ToHex(byte[] bytes)
    {
        var result = new StringBuilder(bytes.Length * 2);
        foreach (byte value in bytes) result.Append(value.ToString("x2"));
        return result.ToString();
    }

    static byte[] ReadVerified(string name)
    {
        PayloadCatalogEntry entry;
        if (Path.GetFileName(name) != name || !Files.TryGetValue(name, out entry))
            throw new FileNotFoundException("許可されていないpayloadファイルです", name);
        string path = Path.GetFullPath(Path.Combine(PayloadRoot, name));
        string prefix = PayloadRoot.TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar;
        if (!path.StartsWith(prefix, StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("payloadのパスが不正です: " + name);
        if (!File.Exists(path))
            throw new FileNotFoundException("payloadファイルがありません。ZIPをすべて展開してください", path);
        if ((File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0)
            throw new InvalidDataException("リンクされたpayloadファイルは使用できません: " + name);

        byte[] content = File.ReadAllBytes(path);
        if (content.LongLength != entry.size)
            throw new InvalidDataException("payloadのサイズが一致しません: " + name);
        byte[] digest;
        using (SHA256 sha = SHA256.Create()) digest = sha.ComputeHash(content);
        if (!string.Equals(ToHex(digest), entry.sha256, StringComparison.Ordinal))
            throw new InvalidDataException("payloadのSHA-256が一致しません: " + name);
        return content;
    }

    public static void VerifyAll()
    {
        foreach (string name in Files.Keys.OrderBy(delegate(string value) { return value; }, StringComparer.Ordinal))
            ReadVerified(name);
    }

    public static string ReadText(string name)
    {
        return new UTF8Encoding(false, true).GetString(ReadVerified(name));
    }

    public static IEnumerable<string> Match(string pattern)
    {
        string expression = "^" + Regex.Escape(pattern).Replace("\\*", ".*").Replace("\\?", ".") + "$";
        var regex = new Regex(expression, RegexOptions.CultureInvariant);
        return Files.Keys.Where(delegate(string name) { return regex.IsMatch(name); })
                    .OrderBy(delegate(string name) { return name; }, StringComparer.Ordinal);
    }

    public static void WriteFile(string name, string destination)
    {
        byte[] content = ReadVerified(name);
        string directory = Path.GetDirectoryName(destination);
        if (!string.IsNullOrEmpty(directory)) Directory.CreateDirectory(directory);
        string temporary = destination + ".pobjp-" + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            using (var output = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                output.Write(content, 0, content.Length);
            if (File.Exists(destination))
            {
                try { File.Replace(temporary, destination, null); }
                catch (PlatformNotSupportedException)
                {
                    File.Copy(temporary, destination, true);
                    File.Delete(temporary);
                }
                catch (IOException)
                {
                    File.Copy(temporary, destination, true);
                    File.Delete(temporary);
                }
            }
            else
            {
                File.Move(temporary, destination);
            }
        }
        finally
        {
            if (File.Exists(temporary)) File.Delete(temporary);
        }
    }
}

sealed class InstallerEngine
{
    static readonly UTF8Encoding Utf8NoBom = new UTF8Encoding(false, true);
    readonly PatchManifest manifest;
    readonly Action<string> log;

    public InstallerEngine(Action<string> logger)
    {
        log = logger ?? delegate { };
        manifest = new JavaScriptSerializer().Deserialize<PatchManifest>(
            PayloadCatalog.ReadText("patch_manifest.json"));
        if (manifest == null || manifest.version != 2 || manifest.patches == null ||
            manifest.copyFiles == null || manifest.generatedFiles == null ||
            manifest.cleanupFiles == null)
            throw new InvalidDataException("パッチマニフェストの形式が不正です");
    }

    public void VerifyPayload()
    {
        PayloadCatalog.VerifyAll();
        foreach (string name in manifest.copyFiles)
            if (!PayloadCatalog.Contains(name)) throw new InvalidDataException("必要ファイルがありません: " + name);
        foreach (string pattern in manifest.generatedFiles)
            if (!PayloadCatalog.Match(pattern).Any()) throw new InvalidDataException("生成済みアセットがありません: " + pattern);
        if (!PayloadCatalog.Contains("THIRD-PARTY-NOTICES.txt"))
            throw new InvalidDataException("第三者ライセンス表示がありません");
    }

    static string ReadUtf8(string path)
    {
        return File.ReadAllText(path, Utf8NoBom).Replace("\r\n", "\n");
    }

    static void WriteUtf8(string path, string text)
    {
        string temporary = path + ".pobjp-" + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            File.WriteAllText(temporary, text, Utf8NoBom);
            if (File.Exists(path))
            {
                try { File.Replace(temporary, path, null); }
                catch (IOException)
                {
                    File.Copy(temporary, path, true);
                    File.Delete(temporary);
                }
            }
            else File.Move(temporary, path);
        }
        finally
        {
            if (File.Exists(temporary)) File.Delete(temporary);
        }
    }

    static string ApplyOperations(string text, PatchOperation[] operations, List<string> warnings)
    {
        if (operations == null) return text;
        foreach (PatchOperation operation in operations)
        {
            string find = operation.find ?? "";
            string replace = operation.replace ?? "";
            if (find.Length == 0) throw new InvalidDataException("空のパッチ検索文字列です");
            int index;
            if (replace.Length >= find.Length)
            {
                if (text.IndexOf(replace, StringComparison.Ordinal) >= 0) continue;
                index = text.IndexOf(find, StringComparison.Ordinal);
                if (index >= 0)
                    text = text.Substring(0, index) + replace + text.Substring(index + find.Length);
                else if (!operation.optional)
                    warnings.Add(find.Substring(0, Math.Min(40, find.Length)));
            }
            else
            {
                index = text.IndexOf(find, StringComparison.Ordinal);
                if (index >= 0)
                    text = text.Substring(0, index) + replace + text.Substring(index + find.Length);
                else if (text.IndexOf(replace, StringComparison.Ordinal) >= 0)
                    continue;
                else if (!operation.optional)
                    warnings.Add(find.Substring(0, Math.Min(40, find.Length)));
            }
        }
        return text;
    }

    static string ValidateTarget(string target)
    {
        if (string.IsNullOrWhiteSpace(target)) throw new ArgumentException("PoBフォルダを指定してください");
        string full = Path.GetFullPath(target.Trim().Trim('"'));
        if (!File.Exists(Path.Combine(full, "Launch.lua")))
            throw new DirectoryNotFoundException(full + " に Launch.lua がありません");
        return full;
    }

    static string TargetPath(string target, string relative)
    {
        if (string.IsNullOrEmpty(relative) || Path.IsPathRooted(relative))
            throw new InvalidDataException("不正なマニフェストパス: " + relative);
        string root = Path.GetFullPath(target).TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar;
        string result = Path.GetFullPath(Path.Combine(root, relative.Replace('/', Path.DirectorySeparatorChar)));
        if (!result.StartsWith(root, StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("対象外への書き込みは拒否されました: " + relative);
        return result;
    }

    public void Install(string target)
    {
        target = ValidateTarget(target);
        VerifyPayload();
        foreach (PatchDefinition patch in manifest.patches)
        {
            string path = TargetPath(target, patch.path);
            if (!File.Exists(path))
            {
                if (patch.required) throw new FileNotFoundException(patch.path + " が見つかりません", path);
                log("警告: " + patch.path + " がないためスキップ");
                continue;
            }
            string text = ReadUtf8(path);
            bool already = patch.isPatchedIf != null && patch.isPatchedIf.Any(
                delegate(string marker) { return text.IndexOf(marker, StringComparison.Ordinal) >= 0; });
            var warnings = new List<string>();
            string updated = ApplyOperations(text, patch.apply, warnings);
            if (!string.Equals(updated, text, StringComparison.Ordinal))
            {
                if (!already) File.Copy(path, path + manifest.backupSuffix, true);
                WriteUtf8(path, updated);
                log(patch.path + ": " + patch.label + " を適用");
            }
            else if (already) log(patch.path + ": 適用済み");
            if (warnings.Count > 0) log("警告: " + patch.path + " のアンカーが見つかりません");
        }

        int copied = 0;
        foreach (string name in manifest.copyFiles)
        {
            PayloadCatalog.WriteFile(name, TargetPath(target, name));
            copied++;
        }
        foreach (string pattern in manifest.generatedFiles)
        {
            foreach (string name in PayloadCatalog.Match(pattern))
            {
                PayloadCatalog.WriteFile(name, TargetPath(target, name));
                copied++;
            }
        }
        log("ゲーム内辞書: 検証済み同梱payloadを配置");
        log("翻訳ファイルと生成済みアセット " + copied + " 件を配置");
        log("");
        log("=== 完了！PoB を起動してください ===");
    }

    public void Uninstall(string target)
    {
        target = ValidateTarget(target);
        foreach (PatchDefinition patch in manifest.patches)
        {
            string path = TargetPath(target, patch.path);
            string backup = path + manifest.backupSuffix;
            if (File.Exists(backup) && File.Exists(path)
                && ReadUtf8(path).IndexOf(manifest.marker ?? "-- JP-HOOK", StringComparison.Ordinal) < 0)
            {
                // PoB本体の更新で公式版に置き換わっている。古いバックアップへ戻さない。
                File.Delete(backup);
                log(patch.path + ": 古いバックアップを破棄 (本体更新済み)");
            }
            else if (File.Exists(backup))
            {
                File.Copy(backup, path, true);
                File.Delete(backup);
                log(patch.path + ": バックアップから復元");
            }
            else if (File.Exists(path))
            {
                string text = ReadUtf8(path);
                var warnings = new List<string>();
                string restored = ApplyOperations(text, patch.unapply, warnings);
                if (!string.Equals(restored, text, StringComparison.Ordinal))
                {
                    WriteUtf8(path, restored);
                    log(patch.path + ": 逆置換で復元");
                }
            }
        }
        foreach (string name in manifest.copyFiles)
        {
            string path = TargetPath(target, name);
            if (File.Exists(path)) File.Delete(path);
        }
        foreach (string pattern in manifest.generatedFiles)
        {
            foreach (string path in Directory.GetFiles(target, pattern, SearchOption.TopDirectoryOnly))
                File.Delete(path);
        }
        foreach (string name in manifest.cleanupFiles)
        {
            string path = TargetPath(target, name);
            if (File.Exists(path)) File.Delete(path);
        }
        log("翻訳ファイルと生成アセットを削除");
        log("");
        log("=== アンインストール完了 ===");
    }

    public static IEnumerable<string> FindCandidates()
    {
        var roots = new List<string>();
        roots.Add(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "Path of Building Community"));
        roots.Add(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "Path of Building"));
        roots.Add(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs", "Path of Building Community"));
        roots.Add(@"C:\Path of Building Community");
        roots.Add(@"C:\Path of Building");
        AddRegistryLocations(roots, RegistryHive.CurrentUser, RegistryView.Default);
        AddRegistryLocations(roots, RegistryHive.LocalMachine, RegistryView.Registry64);
        AddRegistryLocations(roots, RegistryHive.LocalMachine, RegistryView.Registry32);

        var found = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (string raw in roots)
        {
            if (string.IsNullOrWhiteSpace(raw)) continue;
            try
            {
                string root = Path.GetFullPath(raw.Trim().Trim('"'));
                if (File.Exists(Path.Combine(root, "Launch.lua"))) found.Add(root);
                else
                {
                    string src = Path.Combine(root, "src");
                    if (File.Exists(Path.Combine(src, "Launch.lua"))) found.Add(src);
                }
            }
            catch { }
        }
        return found;
    }

    static void AddRegistryLocations(List<string> roots, RegistryHive hive, RegistryView view)
    {
        try
        {
            using (RegistryKey baseKey = RegistryKey.OpenBaseKey(hive, view))
            using (RegistryKey uninstall = baseKey.OpenSubKey(@"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall"))
            {
                if (uninstall == null) return;
                foreach (string subName in uninstall.GetSubKeyNames())
                {
                    using (RegistryKey sub = uninstall.OpenSubKey(subName))
                    {
                        if (sub == null) continue;
                        string display = sub.GetValue("DisplayName") as string;
                        string location = sub.GetValue("InstallLocation") as string;
                        if (!string.IsNullOrEmpty(display) && display.StartsWith("Path of Building", StringComparison.OrdinalIgnoreCase) &&
                            !string.IsNullOrEmpty(location)) roots.Add(location);
                    }
                }
            }
        }
        catch { }
    }
}

static class InstallerWindow
{
    public static void Show()
    {
        var form = new Form();
        form.Text = "PoB 日本語化 インストーラ (pob-jp-hook)";
        form.ClientSize = new Size(620, 440);
        form.StartPosition = FormStartPosition.CenterScreen;
        form.FormBorderStyle = FormBorderStyle.FixedDialog;
        form.MaximizeBox = false;
        try { form.Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath); } catch { }

        var label = new Label { Text = "Path of Building のインストールフォルダ (Launch.lua があるフォルダ):", Left = 12, Top = 12, AutoSize = true };
        var pathBox = new TextBox { Left = 12, Top = 34, Width = 500 };
        var browse = new Button { Text = "参照...", Left = 520, Top = 32, Width = 85, Height = 27 };
        var status = new Label { Left = 12, Top = 67, Width = 590, Height = 20 };
        var install = new Button { Text = "インストール / 更新", Left = 12, Top = 94, Width = 210, Height = 36 };
        var uninstall = new Button { Text = "アンインストール", Left = 234, Top = 94, Width = 175, Height = 36 };
        var licenses = new Button { Text = "第三者ライセンス", Left = 421, Top = 94, Width = 184, Height = 36 };
        var logBox = new TextBox { Left = 12, Top = 143, Width = 593, Height = 282, Multiline = true, ScrollBars = ScrollBars.Vertical, ReadOnly = true, Font = new Font("MS Gothic", 9) };
        form.Controls.AddRange(new Control[] { label, pathBox, browse, status, install, uninstall, licenses, logBox });

        Action updateStatus = delegate
        {
            bool hasLaunch = false;
            bool hasHook = false;
            try
            {
                hasLaunch = File.Exists(Path.Combine(pathBox.Text, "Launch.lua"));
                hasHook = hasLaunch && File.Exists(Path.Combine(pathBox.Text, "JPHook.lua"));
            }
            catch { }
            if (hasLaunch)
            {
                status.Text = hasHook ? "状態: 日本語化 導入済み" : "状態: PoB を検出 (未導入)";
                status.ForeColor = hasHook ? Color.DarkGreen : Color.DarkBlue;
                install.Enabled = true;
                uninstall.Enabled = hasHook;
            }
            else
            {
                status.Text = "状態: フォルダに Launch.lua が見つかりません";
                status.ForeColor = Color.DarkRed;
                install.Enabled = false;
                uninstall.Enabled = false;
            }
        };

        Action<string> appendLog = delegate(string line)
        {
            logBox.AppendText(line + Environment.NewLine);
            Application.DoEvents();
        };
        var engine = new InstallerEngine(appendLog);
        pathBox.TextChanged += delegate { updateStatus(); };
        browse.Click += delegate
        {
            using (var dialog = new FolderBrowserDialog { Description = "Path of Building のフォルダを選択" })
                if (dialog.ShowDialog(form) == DialogResult.OK) pathBox.Text = dialog.SelectedPath;
        };
        install.Click += delegate
        {
            logBox.Clear(); install.Enabled = uninstall.Enabled = false;
            try { engine.Install(pathBox.Text); }
            catch (Exception ex) { appendLog("エラー: " + ex.Message); }
            finally { updateStatus(); }
        };
        uninstall.Click += delegate
        {
            if (MessageBox.Show(form, "日本語化を完全に解除します。よろしいですか?", "確認", MessageBoxButtons.YesNo, MessageBoxIcon.Question) != DialogResult.Yes) return;
            logBox.Clear(); install.Enabled = uninstall.Enabled = false;
            try { engine.Uninstall(pathBox.Text); }
            catch (Exception ex) { appendLog("エラー: " + ex.Message); }
            finally { updateStatus(); }
        };
        licenses.Click += delegate { ShowLicenses(form); };

        string first = InstallerEngine.FindCandidates().FirstOrDefault();
        if (first != null) pathBox.Text = first;
        updateStatus();
        appendLog("PoB のフォルダを確認して「インストール / 更新」を押してください。");
        form.ShowDialog();
        form.Dispose();
    }

    static void ShowLicenses(IWin32Window owner)
    {
        var dialog = new Form { Text = "第三者ライセンス", ClientSize = new Size(720, 520), StartPosition = FormStartPosition.CenterParent };
        string licenseText = PayloadCatalog.ReadText("THIRD-PARTY-NOTICES.txt")
            .Replace("\r\n", "\n").Replace("\r", "\n")
            .Replace("\n", Environment.NewLine);
        var text = new RichTextBox
        {
            Dock = DockStyle.Fill,
            ReadOnly = true,
            WordWrap = true,
            ScrollBars = RichTextBoxScrollBars.ForcedVertical,
            Font = new Font("Consolas", 9),
            BackColor = SystemColors.Window,
            Text = licenseText
        };
        dialog.Controls.Add(text);
        dialog.ShowDialog(owner);
        dialog.Dispose();
    }
}

static class Program
{
    [STAThread]
    static int Main(string[] args)
    {
        try
        {
            if (args.Length > 0 && string.Equals(args[0], "--verify-payload", StringComparison.OrdinalIgnoreCase))
            {
                new InstallerEngine(null).VerifyPayload();
                return 0;
            }
            if (args.Length == 2 && string.Equals(args[0], "--install", StringComparison.OrdinalIgnoreCase))
            {
                new InstallerEngine(null).Install(args[1]);
                return 0;
            }
            if (args.Length == 2 && string.Equals(args[0], "--uninstall", StringComparison.OrdinalIgnoreCase))
            {
                new InstallerEngine(null).Uninstall(args[1]);
                return 0;
            }
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            InstallerWindow.Show();
            return 0;
        }
        catch (Exception ex)
        {
            if (args.Length > 0) return 1;
            MessageBox.Show("セットアップの起動に失敗しました:\n" + ex.Message,
                "pob-jp-hook セットアップ", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }
}
