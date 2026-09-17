# Third-party components

The UI host uses Microsoft.Web.WebView2 SDK **1.0.3485.44**, pinned in the project and NuGet lock file. It is distributed under Microsoft's WebView2 SDK license included beside this file by the build script. The SDK assemblies and x64 WebView2Loader.dll are redistributed unchanged.

- Package: https://www.nuget.org/packages/Microsoft.Web.WebView2/1.0.3485.44
- Official license: https://www.nuget.org/packages/Microsoft.Web.WebView2/1.0.3485.44/License
- Documentation: https://learn.microsoft.com/microsoft-edge/webview2/

The installed Microsoft Edge WebView2 Evergreen runtime is used without copying or installing a browser runtime. Microsoft .NET Framework 4.8 is a Windows prerequisite. Microsoft.NETFramework.ReferenceAssemblies 1.0.3 is build-only and is not distributed with the application.
