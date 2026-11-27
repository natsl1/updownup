import DeskCore
import SwiftUI

struct DeskHistory: View {
  let summary: DaySummary
  @Binding var day: Date
  @Environment(\.calendar) private var calendar
  @Environment(\.accessibilityReduceMotion) private var reduced
  @State private var calendarOpen = false
  @Namespace private var selection

  private func select(_ date: Date) {
    withAnimation(reduced ? nil : .easeInOut(duration: 0.18)) { day = date }
  }
  private func shiftWeek(_ offset: Int) {
    if let date = calendar.date(byAdding: .weekOfYear, value: offset, to: day) { select(date) }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Button { calendarOpen.toggle() } label: {
          Label(day.formatted(.dateTime.month(.wide).year()), systemImage: "calendar")
        }.buttonStyle(DeskPill()).popover(isPresented: $calendarOpen) {
          DeskCalendar(selected: day) { date in
            select(date)
            calendarOpen = false
          }
        }
        Spacer()
        Button { shiftWeek(-1) } label: { Image(systemName: "chevron.left") }.accessibilityLabel("Previous week")
        Button("Today") { select(Date()) }
        Button { shiftWeek(1) } label: { Image(systemName: "chevron.right") }.accessibilityLabel("Next week")
      }.buttonStyle(DeskPill())
      if let week = calendar.dateInterval(of: .weekOfYear, for: day) {
        HStack(spacing: 3) {
          ForEach(0..<7) { offset in
            if let date = calendar.date(byAdding: .day, value: offset, to: week.start) {
              let selected = calendar.isDate(date, inSameDayAs: day)
              Button { select(date) } label: {
                VStack(spacing: 5) {
                  Text(date.formatted(.dateTime.weekday(.abbreviated))).font(.caption)
                  Text(date.formatted(.dateTime.day())).font(.system(.title3, design: .rounded, weight: .semibold))
                }.foregroundStyle(selected ? .white : Studio.ink).padding(.vertical, 8)
                  .frame(maxWidth: .infinity).background {
                    if selected { RoundedRectangle(cornerRadius: 12).fill(Studio.violet).matchedGeometryEffect(id: "day", in: selection) }
                  }.contentShape(Rectangle())
              }.buttonStyle(.plain).accessibilityLabel(date.formatted(date: .complete, time: .omitted))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
          }
        }.padding(4).deskPaper()
      }
      DayMetrics(day: summary)
        .contentTransition(reduced ? .identity : .opacity)
        .animation(reduced ? nil : .easeOut(duration: 0.18), value: day)
      VStack(alignment: .leading, spacing: 12) {
        Text("Day timeline").font(.headline)
        if summary.timeline.isEmpty {
          Text("No sessions recorded for this day.").foregroundStyle(Studio.muted)
        } else {
          if let span = calendar.dateInterval(of: .day, for: day) {
            Canvas { context, size in
              for entry in summary.timeline {
                let x = size.width * entry.start.timeIntervalSince(span.start) / span.duration
                let width = size.width * entry.duration / span.duration
                let rect = CGRect(x: x, y: 0, width: max(1, width), height: size.height)
                context.fill(Path(rect), with: .color(entry.position == .standing ? Studio.teal : Studio.violet))
              }
            }.frame(height: 12).background(Studio.ink.opacity(0.07)).clipShape(Capsule()).accessibilityHidden(true)
            HStack { Text("00:00"); Spacer(); Text("24:00") }.font(.caption2).foregroundStyle(Studio.muted)
          }
          Text("Longest sitting · " + clockText(summary.longest)).font(.subheadline)
          ForEach(summary.timeline.reversed()) { entry in
            Divider()
            HStack(spacing: 10) {
              let high = entry.position == .standing
              Image(systemName: high ? "figure.stand" : "chair.fill").foregroundStyle(high ? Studio.teal : Studio.violet)
                .frame(width: 30, height: 30).background((high ? Studio.teal : Studio.violet).opacity(0.09), in: Circle())
              VStack(alignment: .leading, spacing: 2) {
                Text(entry.position.rawValue).font(.subheadline.weight(.semibold))
                Text(entry.start.formatted(date: .omitted, time: .standard) + " – " + entry.end.formatted(date: .omitted, time: .standard))
                  .font(.caption).foregroundStyle(Studio.muted)
              }
              Spacer()
              Text(clockText(entry.duration)).font(.system(.body, design: .rounded, weight: .medium)).monospacedDigit()
            }
          }
        }
      }.padding(16).frame(maxWidth: .infinity, alignment: .leading).deskPaper()
    }
  }
}

private struct DeskCalendar: View {
  let selected: Date
  let choose: (Date) -> Void
  @State private var page: Date
  @State private var choosingMonth = false
  @Environment(\.calendar) private var calendar
  @Environment(\.accessibilityReduceMotion) private var reduced

  init(selected: Date, choose: @escaping (Date) -> Void) {
    self.selected = selected
    self.choose = choose
    _page = State(initialValue: selected)
  }

  var body: some View {
    VStack(spacing: 12) {
      HStack {
        Button { choosingMonth.toggle() } label: {
          HStack(spacing: 6) {
            Text(choosingMonth ? page.formatted(.dateTime.year()) : page.formatted(.dateTime.month(.wide).year()))
            Image(systemName: "chevron.up.chevron.down").font(.caption2)
          }
        }.accessibilityHint("Choose a month")
        Spacer()
        arrow(-1)
        arrow(1)
      }.buttonStyle(DeskPill())
      if choosingMonth, let year = calendar.dateInterval(of: .year, for: page),
         let months = calendar.range(of: .month, in: .year, for: page) {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 5) {
          ForEach(0..<months.count, id: \.self) { offset in
            if let date = calendar.date(byAdding: .month, value: offset, to: year.start) {
              cell(date.formatted(.dateTime.month(.abbreviated)), date: date,
                   chosen: calendar.isDate(date, equalTo: page, toGranularity: .month)) {
                page = date
                choosingMonth = false
              }
            }
          }
        }
      } else if let month = calendar.dateInterval(of: .month, for: page),
                let days = calendar.range(of: .day, in: .month, for: page) {
        let blank = (calendar.component(.weekday, from: month.start) - calendar.firstWeekday + 7) % 7
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 7), spacing: 3) {
          ForEach(0..<7) { i in
            Text(calendar.veryShortStandaloneWeekdaySymbols[(calendar.firstWeekday - 1 + i) % 7])
              .font(.caption2.weight(.semibold)).foregroundStyle(Studio.muted).accessibilityHidden(true)
          }
          ForEach(0..<blank, id: \.self) { _ in Color.clear.frame(height: 30).accessibilityHidden(true) }
          ForEach(0..<days.count, id: \.self) { offset in
            if let date = calendar.date(byAdding: .day, value: offset, to: month.start) {
              cell(date.formatted(.dateTime.day()), date: date, chosen: calendar.isDate(date, inSameDayAs: selected)) {
                choose(date)
              }
            }
          }
        }
      }
    }.padding(14).frame(width: 290)
      .background(Studio.paper)
      .animation(reduced ? nil : .easeOut(duration: 0.15), value: choosingMonth)
      .animation(reduced ? nil : .easeOut(duration: 0.15), value: page)
  }

  private func arrow(_ offset: Int) -> some View {
    let unit: Calendar.Component = choosingMonth ? .year : .month
    return Button {
      if let start = calendar.dateInterval(of: unit, for: page)?.start,
         let date = calendar.date(byAdding: unit, value: offset, to: start) { page = date }
    } label: { Image(systemName: offset < 0 ? "chevron.left" : "chevron.right") }
      .accessibilityLabel((offset < 0 ? "Previous " : "Next ") + (choosingMonth ? "year" : "month"))
  }

  private func cell(_ text: String, date: Date, chosen: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(text).font(.system(.subheadline, design: .rounded, weight: .semibold))
        .frame(maxWidth: .infinity, minHeight: 30)
        .foregroundStyle(chosen ? Color.white : Studio.ink)
        .background(chosen ? Studio.violet : .clear, in: RoundedRectangle(cornerRadius: 9))
        .contentShape(Rectangle())
    }.buttonStyle(.plain)
      .accessibilityLabel(choosingMonth ? date.formatted(.dateTime.month(.wide).year()) : date.formatted(date: .complete, time: .omitted))
      .accessibilityAddTraits(chosen ? .isSelected : [])
  }
}
