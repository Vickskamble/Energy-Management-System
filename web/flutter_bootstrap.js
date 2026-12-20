{{flutter_js}}
{{flutter_build_config}}

// Append the deployed build id to main.dart.js so mobile browsers can never
// run an older cached bundle after a new deploy.
(function () {
  var buildId = window.__EMS_BUILD_ID__ || String(Date.now());
  var builds = (_flutter.buildConfig && _flutter.buildConfig.builds) || [];
  for (var i = 0; i < builds.length; i++) {
    var build = builds[i];
    if (build && build.mainJsPath) {
      build.mainJsPath = build.mainJsPath.split('?')[0] + '?v=' + encodeURIComponent(buildId);
    }
  }
})();

_flutter.loader.load({
  config: {
    useLocalCanvasKit: true,
    canvasKitBaseUrl: 'canvaskit'
  }
});
