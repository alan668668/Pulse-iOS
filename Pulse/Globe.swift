import SwiftUI
import simd

private enum Sphere {
    typealias V = SIMD3<Double>
    static func point(_ lon:Double,_ lat:Double) -> V {
        let x=lon*Double.pi/180, y=lat*Double.pi/180
        return V(cos(y)*sin(x),sin(y),cos(y)*cos(x))
    }
    // Natural Earth 1:110m land, resampled to an approximately equal-area dot grid.
    static let land:[V] = {
        guard let url=Bundle.main.url(forResource:"Land",withExtension:"json"),
              let data=try? Data(contentsOf:url),let pairs=try? JSONDecoder().decode([[Double]].self,from:data) else { return [] }
        return pairs.compactMap { $0.count==2 ? point($0[0],$0[1]) : nil }
    }()
    static let grid:[[V]] = {
        var lines=[[V]]()
        for lat in stride(from:-60,through:60,by:30) {
            lines.append(stride(from:-180,through:180,by:4).map { point(Double($0),Double(lat)) })
        }
        for lon in stride(from:-180,to:180,by:30) {
            lines.append(stride(from:-90,through:90,by:3).map { point(Double(lon),Double($0)) })
        }
        return lines
    }()
    static func arc(_ a:V,_ b:V) -> [V] {
        let d=min(1,max(-1,simd_dot(a,b)))
        let angle=acos(d)
        if angle<0.00001 { return [a,b] }
        let axis=abs(a.y)<0.9 ? V(0,1,0) : V(1,0,0)
        let tangent=simd_normalize(d < -0.99999999 ? simd_cross(a,axis) : b-a*d)
        return (0...64).map { i in
            let t=Double(i)/64
            let height=1+min(0.16,angle*0.14)*sin(.pi*t)
            return (a*cos(angle*t)+tangent*sin(angle*t))*height
        }
    }
}

struct RouteGlobe: View {
    @Environment(\.pulseWide) private var wide
    let hops:[Hop]
    let exit:Place?
    let selected:Int?
    let reset:Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var longitude=112.0
    @State private var latitude=24.0
    @State private var zoom=1.0
    @GestureState private var drag=CGSize.zero
    @GestureState private var factor:CGFloat=1
    private func focus() {
        let p=hops.first(where:{ $0.id==selected })?.place ?? hops.first?.place ?? exit
        longitude=p?.longitude ?? 112
        latitude=p?.latitude ?? 24
        zoom=selected == nil ? 1 : 2
    }
    var body: some View {
        TimelineView(.animation(minimumInterval:1.0/20,paused:reduceMotion || hops.count<2)) { clock in
            Canvas { context,size in
                draw(&context,size,clock.date.timeIntervalSinceReferenceDate)
            }
        }
        .frame(height:wide ? 385 : 312).background(Color(red:0.015,green:0.05,blue:0.10))
        .clipShape(RoundedRectangle(cornerRadius:17))
        .gesture(DragGesture(minimumDistance:6)
            .updating($drag) { value,state,_ in state=value.translation }
            .onEnded { v in
                longitude-=Double(v.translation.width)*0.45/zoom
                latitude=min(89,max(-89,latitude+Double(v.translation.height)*0.45/zoom))
            })
        .simultaneousGesture(MagnificationGesture()
            .updating($factor) { value,state,_ in state=value }
            .onEnded { zoom=min(5,max(1,zoom*Double($0))) })
        .onAppear { focus() }
        .onChange(of:selected) { _,_ in focus() }
        .onChange(of:reset) { _,_ in focus() }
        .onChange(of:hops.first?.ip) { _,_ in focus() }
        .accessibilityLabel("三维路径地图，\(hops.count) 个定位跳点，详细位置见下方列表")
    }

    private func draw(_ ctx:inout GraphicsContext,_ size:CGSize,_ seconds:Double) {
        let center=CGPoint(x:size.width/2,y:size.height/2)
        let radius=min(size.width,size.height)*0.43*CGFloat(min(5,max(1,zoom*Double(factor))))
        let lon=longitude-Double(drag.width)*0.45/zoom
        let lat=min(89,max(-89,latitude+Double(drag.height)*0.45/zoom))
        let facing=Sphere.point(lon,lat)
        let right=Sphere.point(lon+90,0)
        let up=simd_cross(facing,right)
        func project(_ p:Sphere.V) -> CGPoint? {
            let z=simd_dot(facing,p)
            if z<0 && simd_length_squared(p)-z*z<1.000001 { return nil }
            return CGPoint(x:center.x+CGFloat(simd_dot(p,right))*radius,y:center.y-CGFloat(simd_dot(p,up))*radius)
        }
        func circle(_ p:CGPoint,_ r:CGFloat) -> CGRect {
            CGRect(x:p.x-r,y:p.y-r,width:2*r,height:2*r)
        }
        let ocean=Path(ellipseIn:circle(center,radius))
        let colors=[Color(red:0.055,green:0.29,blue:0.39),Color(red:0.025,green:0.11,blue:0.19),Color.cyan.opacity(0.38)]
        ctx.fill(ocean,with:.radialGradient(Gradient(colors:colors),center:center,startRadius:0,endRadius:radius))
        ctx.stroke(ocean,with:.color(.cyan.opacity(0.6)),lineWidth:1)
        func path(_ points:[Sphere.V]) -> Path {
            var p=Path()
            var start=true
            for v in points {
                guard let xy=project(v) else { start=true; continue }
                if start { p.move(to:xy) } else { p.addLine(to:xy) }
                start=false
            }
            return p
        }
        for line in Sphere.grid { ctx.stroke(path(line),with:.color(.cyan.opacity(0.18)),lineWidth:0.55) }
        var land=Path()
        for v in Sphere.land {
            guard let xy=project(v) else { continue }
            land.addEllipse(in:circle(xy,radius*0.0085))
        }
        ctx.fill(land,with:.color(.mint.opacity(0.62)))
        let dots=hops.compactMap { h -> (Hop,Sphere.V)? in
            guard let p=h.place else { return nil }
            return (h,Sphere.point(p.longitude,p.latitude))
        }
        for (a,b) in zip(dots,dots.dropFirst()) {
            let arc=Sphere.arc(a.1,b.1)
            let line=path(arc)
            ctx.stroke(line,with:.color(.cyan.opacity(0.32)),lineWidth:5)
            ctx.stroke(line,with:.color(.white.opacity(0.88)),lineWidth:1.5)
            let t=seconds.truncatingRemainder(dividingBy:2.4)/2.4
            if !reduceMotion,let xy=project(arc[Int(t*Double(arc.count-1))]) {
                ctx.fill(Path(ellipseIn:circle(xy,3)),with:.color(.yellow))
            }
        }
        if let exit,let xy=project(Sphere.point(exit.longitude,exit.latitude)) {
            ctx.stroke(Path(ellipseIn:circle(xy,12)),with:.color(.purple),lineWidth:3)
        }
        var shown=[CGPoint]()
        for (hop,p) in dots.sorted(by:{ $0.0.id==selected && $1.0.id != selected }) {
            guard let xy=project(p) else { continue }
            if shown.contains(where:{ hypot($0.x-xy.x,$0.y-xy.y)<17 }) { continue }
            shown.append(xy)
            let tint:Color = hop.id==selected ? .white : (hop.ms<80 ? .mint : (hop.ms<200 ? .yellow : .red))
            ctx.fill(Path(ellipseIn:circle(xy,9)),with:.color(tint))
            ctx.draw(Text("\(hop.id)").font(.system(size:10,weight:.bold)).foregroundColor(.black),at:xy)
        }
    }
}

/// Decorative rotating Earth, centered on the most recent exit when available.
struct OverviewGlobe: View {
    let place: Place?
    let animated: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let moving = animated && !reduceMotion
        TimelineView(.animation(minimumInterval: 1.0 / 12, paused: !moving)) { clock in
            let seconds = moving ? clock.date.timeIntervalSinceReferenceDate : 0
            Canvas { context, size in
                draw(&context, size: size, phase: sin(seconds * 0.25))
            }
        }.accessibilityHidden(true).allowsHitTesting(false)
    }

    private func draw(_ ctx: inout GraphicsContext, size: CGSize, phase: Double) {
        let r = min(size.width, size.height) * 0.48
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let longitude = (place?.longitude ?? 119) + phase * 16
        let facing = Sphere.point(longitude, place?.latitude ?? 25)
        let right = Sphere.point(longitude + 90, 0)
        let up = simd_cross(facing, right)
        func projected(_ v: Sphere.V) -> CGPoint? {
            guard simd_dot(v, facing) > 0 else { return nil }
            return CGPoint(x: center.x + r * CGFloat(simd_dot(v, right)),
                           y: center.y - r * CGFloat(simd_dot(v, up)))
        }
        func disc(_ p: CGPoint, _ radius: CGFloat) -> CGRect {
            CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)
        }
        let ocean = Path(ellipseIn: disc(center, r))
        let blue = Gradient(colors: [.pulseBlue, .pulseBlue, .blue, .cyan])
        ctx.fill(ocean, with: .radialGradient(blue, center: center, startRadius: 0, endRadius: r))
        ctx.stroke(ocean, with: .color(.white.opacity(0.7)), lineWidth: 1)
        var grid = Path()
        for line in Sphere.grid {
            var pen = false
            for v in line {
                guard let p = projected(v) else { pen = false; continue }
                if pen { grid.addLine(to: p) } else { grid.move(to: p) }
                pen = true
            }
        }
        ctx.stroke(grid, with: .color(.white.opacity(0.26)), lineWidth: 0.5)
        var dots = Path()
        for v in Sphere.land {
            if let p = projected(v) { dots.addEllipse(in: disc(p, 0.82)) }
        }
        ctx.fill(dots, with: .color(.white.opacity(0.7)))
        if let place, let p = projected(Sphere.point(place.longitude, place.latitude)) {
            ctx.fill(Path(ellipseIn: disc(p, 9)), with: .color(.mint.opacity(0.6)))
            ctx.fill(Path(ellipseIn: disc(p, 4)), with: .color(.white))
        }
    }
}
