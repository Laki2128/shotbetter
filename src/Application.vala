/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright 2010-2011 Yorba Foundation
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <https://www.gnu.org/licenses/>.
 */

public class Application {
    private static Application instance = null;
    
    public virtual signal void starting() {
    }
    
    public virtual signal void exiting(bool panicked) {
    }
    
    private bool running = false;
    private bool exiting_fired = false;
    
    private Application() {
    }
    
    public static void init() {
        get_instance();
    }

    // Vala registers plain (non-GObject) classes as fundamental GTypes.
    // g_type_fundamental_next() does not reserve an id across threads, so
    // letting a worker be the first to touch two plain classes can abort the
    // process with "cannot register existing fundamental type".  Register
    // every plain type on the main thread before any worker pool starts.
    public static void warm_up_types() {
        ensure_type(typeof(AbstractSemaphore));
        ensure_type(typeof(Alteration));
        ensure_type(typeof(AggregateProgressMonitor));
        ensure_type(typeof(UnknownTotalMonitor));
        ensure_type(typeof(AppDirs));
        ensure_type(typeof(Application));
        ensure_type(typeof(BackingFileState));
        ensure_type(typeof(CameraTable));
        ensure_type(typeof(DiscoveredCamera));
        ensure_type(typeof(CommandManager));
        ensure_type(typeof(DataCollection));
        ensure_type(typeof(DataSet));
        ensure_type(typeof(DatabaseTable));
        ensure_type(typeof(DragAndDropHandler));
        ensure_type(typeof(ExporterUI));
        ensure_type(typeof(EditingTool));
        ensure_type(typeof(PhotoCanvas));
        ensure_type(typeof(HermiteGammaApproximationFunction));
        ensure_type(typeof(RGBHistogram));
        ensure_type(typeof(IntensityHistogram));
        ensure_type(typeof(PixelTransformation));
        ensure_type(typeof(PixelTransformationBundle));
        ensure_type(typeof(PixelTransformer));
        ensure_type(typeof(PrintManager));
        ensure_type(typeof(Screensaver));
        ensure_type(typeof(SearchCondition));
        ensure_type(typeof(SavedSearchTable));
        ensure_type(typeof(SearchFilterActions));
        ensure_type(typeof(TextAction));
        ensure_type(typeof(SetBackgroundSlideshowDialog));
        ensure_type(typeof(SourceBacklink));
        ensure_type(typeof(SourceHoldingTank));
        ensure_type(typeof(SourceProxy));
        ensure_type(typeof(SourceSnapshot));
        ensure_type(typeof(ThemeLoader));
        ensure_type(typeof(TombstonedFile));
        ensure_type(typeof(TransactionController));
        ensure_type(typeof(TransitionClock));
        ensure_type(typeof(TransitionEffectsManager));
        ensure_type(typeof(ViewFilter));
        ensure_type(typeof(ViewManager));
        ensure_type(typeof(ViewCollection.Monitor));
        ensure_type(typeof(Workers));
        ensure_type(typeof(MediaCollectionRegistry));
        ensure_type(typeof(MonitorableUpdates));
        ensure_type(typeof(Int64Keys));
        ensure_type(typeof(KeyValueMap));
        ensure_type(typeof(Float32Codec));
        ensure_type(typeof(VectorMath));
        ensure_type(typeof(OneShotScheduler));
        ensure_type(typeof(OpTimer));
        ensure_type(typeof(Analysis.OcrNaming));
        ensure_type(typeof(Analysis.OcrText));
        ensure_type(typeof(ContentSearch.SearchScore));
        ensure_type(typeof(Core.Tracker));
        ensure_type(typeof(InjectionGroup));
        ensure_type(typeof(TextEntryDialogMediator));
        ensure_type(typeof(VideoSupport));
        ensure_type(typeof(GPhoto.ContextWrapper));
        ensure_type(typeof(GRaw.ProcessedImage));
        ensure_type(typeof(GRaw.Processor));
        ensure_type(typeof(ImportUI.QuestionParams));

        BackgroundJob.warm_up_types();
        BatchImport.warm_up_types();
        Plugins.warm_up_types();
        Config.warm_up_types();
        DirectoryMonitor.warm_up_types();
        DesktopIntegration.warm_up_types();
        LibraryMonitor.warm_up_types();
        Photo.warm_up_types();
        VideoSupport.warm_up_types();
        ThumbnailCache.warm_up_types();
        PreferencesDialog.warm_up_types();
        CheckerboardLayout.warm_up_types();
        EditingHostPage.warm_up_types();
        SavedSearchDialog.warm_up_types();
        Sidebar.Branch.warm_up_types();
    }

    public static void ensure_type(GLib.Type type) {
    }
    
    public static void terminate() {
        get_instance().exit();
    }
    
    public static Application get_instance() {
        if (instance == null)
            instance = new Application();
        
        return instance;
    }
    
    public void start() {
        if (running)
            return;
        
        running = true;
        
        starting();
        Gtk.main();
        
        running = false;
    }
    
    public void exit() {
        // only fire this once, but thanks to terminate(), it will be fired at least once (even
        // if start() is not called and "starting" is not fired)
        if (exiting_fired || !running)
            return;
        
        exiting_fired = true;
        
        exiting(false);
        Gtk.main_quit();
    }
    
    // This will fire the exiting signal with panicked set to true, but only if exit() hasn't
    // already been called.  This call will immediately halt the application.
    public void panic() {
        if (!exiting_fired) {
            exiting_fired = true;
            exiting(true);
        }
        
        Posix.exit(1);
    }
}

