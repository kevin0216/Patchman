// Nextman Lite (NW-ZX300): no DSEE. libpm_dseeoff.so is preloaded into Sony's sound daemon
// (hagodaemon SoundServiceFw, $ROOT/preload/SoundServiceFw.so, as Nextman's DSEE Ultimate shim is)
// and answers Sony's DSEE HX filter "no" for every track, whatever Sony's own DSEE HX setting says
// (its row is hidden in Sound Settings).
//
// Sony's DSEE filter asks pst::services::sound::mobile::DseeHxCustom::CheckAudioInfo (through the
// PLT; its only caller is DseeHxCustom::ConfigureEffect) whether it takes a track. A refused track
// goes Sony's own way without DSEE: Sony never sets the DSX engine up for it and never runs it
// (EffectExecuteDSX), so its CPU time is saved. Nextman's DSEE Ultimate shim refuses hi-res tracks
// the same way (native/dsee.cpp in Nextman, r40), which was checked on the player.
extern "C" {
__attribute__((visibility("default"))) int _ZN3pst8services5sound6mobile12DseeHxCustom14CheckAudioInfoERKNS1_10TrackParamE(void *, const unsigned char *) {
    return 0;
}
}
