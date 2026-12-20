import Foundation
import QuartzCore

// No second viewport. Only visible card geometry and up to three resident JPEGs
// cross the boundary between two listings.
public struct GridTransition {
    public init(route: Route) { self.route = route }
    public enum Route {
        case descend(CGRect)
        case ascend(String,[GridCell])
        case sideways(CGFloat)
        case chapter([String:GridCell])
        case layout([String:CGRect])
        case neighbors([String:CGRect])
    }
    public var route:Route
    public var since=CACurrentMediaTime()
    public var start:CFTimeInterval?
    public var progress:CGFloat {
        guard let start else {return 0}
        let t=min(1,max(0,(CACurrentMediaTime()-start)/0.215))
        return t*t*(3-2*t)
    }
    public static func slot(_ i:Int,in box:CGRect)->CGRect {
        let w=box.width/3
        if i==0 {return CGRect(x:box.minX,y:box.minY,width:box.width,height:box.height*0.72)}
        return CGRect(x:box.minX+CGFloat(i-1)*w,y:box.minY+box.height*0.72,width:w,height:box.height*0.28)
    }
    public static func mix(_ a:CGRect,_ b:CGRect,_ t:CGFloat)->CGRect {
        CGRect(x:a.minX+(b.minX-a.minX)*t,y:a.minY+(b.minY-a.minY)*t,
               width:a.width+(b.width-a.width)*t,height:a.height+(b.height-a.height)*t)
    }

    /// Hits remain in the same order as their cells. Preview overlays are not interactive.
    public func project(_ cells: inout [GridCell], hits ids: inout [(Int,String,CGRect)],
                        width: CGFloat, progress p: CGFloat, fromWindow: (CGRect) -> CGRect) {
        let n=min(cells.count,ids.count)
        for i in 0..<n {
            let target=cells[i].rect
            var box=target
            switch route {
            case .descend(let origin):
                if i<3 {
                    box=GridTransition.mix(GridTransition.slot(i,in:fromWindow(origin)),target,p)
                } else { cells[i].opacity=Float(p) }
            case .ascend:
                cells[i].opacity=Float(0.18+0.82*p)
            case .chapter(let staged):
                if let card = staged[ids[i].1] {
                    box = GridTransition.mix(fromWindow(card.rect), target, p)
                    if !cells[i].hasImage, card.hasImage {
                        var preview = card
                        preview.rect = box
                        preview.plain = true
                        preview.opacity = Float(1 - p * p)
                        cells.append(preview)
                    }
                } else {
                    box = target.offsetBy(dx: 0, dy: 24 * (1 - p))
                    cells[i].opacity = Float(p)
                }
            case .sideways(let sign):
                box=target.offsetBy(dx:sign*(1-p)*min(66,width*0.09),dy:0)
                cells[i].opacity=Float(0.25+0.75*p)
            case .neighbors(let frames):
                if let source = frames[ids[i].1] {
                    box = GridTransition.mix(fromWindow(source), target, p)
                } else { cells[i].opacity = Float(p) }
            case .layout(let previous):
                if let r=previous[ids[i].1] {box=GridTransition.mix(r,target,p)}
                else {cells[i].opacity=Float(p)}
            }
            cells[i].rect=box
            ids[i].2=box
            let dx=box.minX-target.minX,dy=box.maxY-target.maxY
            cells[i].caption=cells[i].caption.offsetBy(dx:dx,dy:dy)
            cells[i].detailRect=cells[i].detailRect.offsetBy(dx:dx,dy:dy)
            if case .layout=route {
                cells[i].plain=box.width<target.width*0.9
            } else if case .chapter = route { cells[i].plain = false }
            else {cells[i].plain=p<0.8}
        }
        if case .chapter(let staged) = route {
            let matched = Set(ids.prefix(n).map { $0.1 })
            for (id, source) in staged where !matched.contains(id) {
                var card = source
                card.rect = fromWindow(source.rect).offsetBy(dx: 0, dy: -28 * p)
                card.plain = true
                card.opacity = Float(1 - p)
                cells.append(card)
            }
        }
        if case .ascend(let id,let outgoing)=route,
           let target=ids.first(where:{$0.1==id})?.2 {
            for (i,old) in outgoing.enumerated() {
                var c=old
                c.rect=GridTransition.mix(fromWindow(old.rect),GridTransition.slot(i,in:target),p)
                c.opacity=Float(1-p*p)
                c.plain=true;c.overlay=true
                cells.append(c)
            }
        }
    }
}
