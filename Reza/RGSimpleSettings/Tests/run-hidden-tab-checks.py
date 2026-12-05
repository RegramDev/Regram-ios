"""Exercise the production chat list v2 Settings button (shown while the tab bar is hidden) with UI boundary adapters."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
v2 = root / 'submodules/TelegramUI/Components/ChatList/ChatListV2Screen/Sources'
header = (v2 / 'ChatListV2HeaderModel.swift').read_text()
a = header.index('    var settingsButton: NavigationBarComponent.Button? {')
b = header.index('\n    var proxyButton:', a)
getter = header[a:b]
screen = (v2 / 'ChatListV2Screen.swift').read_text()
a = screen.index('    func rgSettingsPressed() {')
pressed = screen[a:screen.index('\n    }\n', a) + 7]
adapters = '''
import Foundation
final class RGSimpleSettings {static let shared=RGSimpleSettings();var bottomBarSettings=Settings()}
struct Settings {var isBottomBarVisible=true}
enum Group {case root,archive}
enum Location {case chatList(Group),forum}
final class UIView {}
final class ContextGesture {}
final class UIImage {
 enum RenderingMode {case alwaysTemplate}
 enum Weight {case regular}
 struct SymbolConfiguration {init(pointSize:Double,weight:Weight){}}
 init(){}
 init?(systemName:String,withConfiguration:SymbolConfiguration){precondition(systemName=="gearshape")}
 func withRenderingMode(_ mode:RenderingMode)->UIImage {self}
}
enum NavigationBarComponent {
 struct OverflowInfo {let title:String;let iconName:String?;let priority:Int?;let image:UIImage?}
 enum Content {case image(UIImage)}
 struct Button {let id:String;let content:Content;let overflow:OverflowInfo;let action:(UIView?)->Void;let contextAction:((UIView,ContextGesture?)->Void)?}
}
struct Strings {let Settings_Title="Settings"}
struct DataValue {let strings=Strings()}
final class Box {func with<T>(_ f:(DataValue)->T)->T {f(DataValue())}}
final class AccountSettings {var menus=0;func tabBarItemContextActionRawUIView(sourceView:UIView,gesture:ContextGesture?){menus+=1}}
protocol TelegramRootControllerInterface:AnyObject {var accountSettingsController:AccountSettings?{get};func openSettings(edit:Bool)}
final class Root:TelegramRootControllerInterface {let accountSettingsController:AccountSettings?=AccountSettings();var opened=0;func openSettings(edit:Bool){precondition(!edit);opened+=1}}
final class Window {let viewController:Any;init(_ root:Root){viewController=root}}
final class Shared {let currentPresentationData=Box();var mainWindow:Window?}
final class Context {let sharedContext=Shared()}
final class Screen {let context:Context;init(_ context:Context){self.context=context}
'''
tests = '''
}
final class Header {
 let context:Context;let location:Location;weak var screen:Screen?
 var rgSettingsEditing=false;var rgSettingsReordering=false
 init(_ context:Context,_ screen:Screen,_ location:Location){self.context=context;self.screen=screen;self.location=location}
'''
end = '''
}
@main enum Tests {static func main() {
 let context=Context();let root=Root();context.sharedContext.mainWindow=Window(root)
 let screen=Screen(context);let header=Header(context,screen,.chatList(.root))
 precondition(header.settingsButton==nil)
 RGSimpleSettings.shared.bottomBarSettings.isBottomBarVisible=false
 let button=header.settingsButton!;precondition(button.id=="rgSettings" && button.overflow.title=="Settings")
 button.action(nil);precondition(root.opened==1)
 button.contextAction?(UIView(),nil);precondition(root.accountSettingsController!.menus==1)
 header.rgSettingsEditing=true;precondition(header.settingsButton==nil)
 header.rgSettingsEditing=false;header.rgSettingsReordering=true;precondition(header.settingsButton==nil)
 header.rgSettingsReordering=false;precondition(header.settingsButton != nil)
 let archive=Header(context,screen,.chatList(.archive)),forum=Header(context,screen,.forum)
 precondition(archive.settingsButton==nil && forum.settingsButton==nil)
 RGSimpleSettings.shared.bottomBarSettings.isBottomBarVisible=true;precondition(header.settingsButton==nil)
 precondition(RGHiddenTabBarPolicy.isHidden(transientlyHidden:false,isTabBarVisible:false))
 precondition(!RGHiddenTabBarPolicy.isHidden(transientlyHidden:false,isTabBarVisible:true))
 precondition(RGHiddenTabBarPolicy.isHidden(transientlyHidden:true,isTabBarVisible:true))
 for visible in [true,false] { for root in [true,false] { for top in [true,false] { for editing in [true,false] { for expanded in [true,false] {
 precondition(RGHiddenTabBarPolicy.canReturnToChats(isTabBarVisible:visible,isRootSettings:root,isTopController:top,editing:editing,avatarExpanded:expanded) == (!visible && root && top && !editing && !expanded))
 }}}}}
 precondition(!RGHiddenTabBarPolicy.completeBackGesture(distance:10,width:390,velocity:100))
 precondition(!RGHiddenTabBarPolicy.completeBackGesture(distance:-10,width:390,velocity:600))
 precondition(RGHiddenTabBarPolicy.completeBackGesture(distance:80,width:390,velocity:0))
 precondition(RGHiddenTabBarPolicy.completeBackGesture(distance:20,width:390,velocity:600))
 print("Chat list v2 hidden-tab Settings button: visibility, tap, account menu, selection, reordering, nested lists and back gesture passed.")
}}
'''
with tempfile.TemporaryDirectory(prefix='regram-hidden-tab-checks-') as directory:
    path = Path(directory)
    (path / 'Tests.swift').write_text(adapters + pressed + tests + getter + end)
    subprocess.run(['xcrun', 'swiftc', '-swift-version', '5', '-warnings-as-errors',
                    str(root / 'Reza/RGSimpleSettings/Sources/RGHiddenTabBarPolicy.swift'),
                    str(path / 'Tests.swift'), '-o', str(path / 'tests')], check=True)
    subprocess.run([str(path / 'tests')], check=True)
