import PhotosUI
import SwiftUI

struct ContactView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.installedMaps) private var installedMaps
    @Environment(\.dismiss) private var dismiss
    @AppStorage() private var mapsChoice: MapsApp
    @AppStorage() private var historyLayout: ContactHistoryLayout
    @State private var noteEditor: RecordEditor<NoteResource>?
    @State private var reminderEditor: RecordEditor<ReminderResource>?
    @State private var activityEditor: RecordEditor<ActivityResource>?
    @State private var contactEditor: RecordEditor<ContactResource>?
    @State private var relationshipEditor: RecordEditor<RelationshipResource>?
    @State private var jobEditor: RecordEditor<JobResource>?
    @State private var lifeEventEditor: RecordEditor<LifeEventResource>?
    @State private var giftEditor: RecordEditor<GiftResource>?
    @State private var completion: RecordCompleter<ReminderResource>?
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var showsPhotoPicker = false
    @State private var confirmingPhotoRemoval = false
    @State private var photoUpload: PhotoUploader?
    @State private var birthdayReminder: BirthdayReminderWriter?
    @State private var savedEditor: RecordEditor<ContactResource>?
    /// The saved editor of a contact now deceased, from when its sheet has closed until the page offers
    /// to delete the reminders.
    @State private var closedEditor: RecordEditor<ContactResource>?
    @State private var reminderOffer: ReminderDeletionOffer?
    @State private var reminderDeleter: ReminderDeleter?
    @State private var archiver: ContactArchiver?
    @State private var confirmingArchive = false
    @State private var reminderHistory: ReminderHistory?
    @State private var showsAllCompletions = false
    let id: ContactID

    /// `birthdayReminder`: a writer already at work for this contact, such as a new contact's.
    init(id: ContactID, birthdayReminder: BirthdayReminderWriter? = nil) {
        self.id = id
        _birthdayReminder = State(initialValue: birthdayReminder)
    }

    var body: some View {
        content
            // Outside `content`, so the sheet stays up while a delete lands, then the page closes.
            .sheet(item: $contactEditor, onDismiss: contactEditorClosed) { editor in
                ContactEditorSheet(editor: editor) { _, _ in
                    followBirthday(after: editor)
                    savedEditor = editor
                }
            }
            .onChange(of: canOfferReminders) { _, can in if can { offerReminders() } }
            // An alert, not a confirmation dialog: iOS 26 and later point a dialog at the view it is
            // attached to, and no view on the page is what this question is about.
            .alert(reminderOffer?.title ?? "", isPresented: offersReminders, presenting: reminderOffer) { offer in
                Button("Delete", role: .destructive) { deleteReminders(offer) }
                    .accessibilityIdentifier("contact-reminders-delete")
                Button("Keep", role: .cancel) {}
                    .accessibilityIdentifier("contact-reminders-keep")
            }
            .reminderDeletionAlert(reminderDeleter) { if model.directory.person(id) == nil { dismiss() } }
            // Outside `content` too: after a 404 the contact leaves the snapshot, and the page closes
            // when the alert does.
            .archiveAlert(archiver) { if model.directory.person(id) == nil { dismiss() } }
    }

    @ViewBuilder private var content: some View {
        if let page = model.directory.page(for: id) {
            let settings = model.fieldSettings
            let sections = detailSections(for: page.person, settings: settings,
                                          maps: installedMaps.effective(mapsChoice),
                                          editable: model.canEdit ? [.employment] : [])
            let openNote: ((EditTarget<NoteResource>) -> Void)? = model.canEdit ? { noteEditor = model.editor($0) } : nil
            let openReminder: ((EditTarget<ReminderResource>) -> Void)? =
                model.canEdit ? { reminderEditor = model.editor($0) } : nil
            let openActivity: ((EditTarget<ActivityResource>) -> Void)? =
                model.canEdit ? { activityEditor = model.editor($0) } : nil
            let openRelationship: ((EditTarget<RelationshipResource>) -> Void)? =
                model.canEdit ? { relationshipEditor = model.editor($0) } : nil
            let openJob: ((EditTarget<JobResource>) -> Void)? = model.canEdit ? { jobEditor = model.editor($0) } : nil
            // Only Meerkat 2.0 has life events and gifts. On 1.8.0 the snapshot holds none, so nothing shows.
            let openLifeEvent: ((EditTarget<LifeEventResource>) -> Void)? =
                model.canEdit && settings.release == .v2 ? { lifeEventEditor = model.editor($0) } : nil
            let openGift: ((EditTarget<GiftResource>) -> Void)? =
                model.canEdit && settings.release == .v2 && !settings.hiddenTabs.contains(.gifts)
                    ? { giftEditor = model.editor($0) } : nil
            let birthday = settings.shownBirthday(page.person.birthday)
            let today = CalendarDay(.now, in: .current)
            List {
                Section {
                    header(page.person, birthday: birthday, isSelf: settings.selfContact == id)
                    // Meerkat's web app offers no reminder of the user's own birthday either.
                    if model.canEdit, settings.selfContact != id, let birthday {
                        birthdayReminderToggle(page.person, birthday: birthday)
                    }
                }
                ForEach(sections.filter { $0.group == .communication }, id: \.group, content: DetailSectionView.init)
                Section("Relationships") {
                    if page.outgoing.isEmpty && page.incoming.isEmpty && openRelationship == nil {
                        Text("None")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(page.outgoing + page.incoming) { tie in
                        // An incoming tie is the other contact's row: it is edited from their page.
                        let edit = openRelationship.flatMap { open in
                            tie.direction == .outgoing ? { open(.existing(RelationshipKey(owner: id, id: tie.rowID))) } : nil
                        }
                        TieRow(tie: tie, gender: settings.shownGender(tie.other.gender),
                               birthday: settings.shownBirthday(tie.other.birthday),
                               dates: tie.period.caption(today: today), edit: edit)
                    }
                    if let openRelationship {
                        Button("Add Relationship", systemImage: "plus") { openRelationship(.new(in: id)) }
                            .accessibilityIdentifier("relationship-add")
                    }
                }
                ForEach(sections.filter { $0.group != .communication }, id: \.group) { section in
                    if section.group == .employment, let openJob {
                        JobSection(title: section.title, jobs: page.person.details.employment.jobs, contact: id,
                                   open: openJob)
                    } else {
                        DetailSectionView(section: section)
                    }
                }
                ReminderSection(rows: reminderRows(for: page.person, today: today),
                                contact: id, open: openReminder, completion: $completion)
                if let reminderHistory {
                    ReminderHistorySection(history: reminderHistory,
                                           completions: historyLayout == .separate ? reminderHistory.completions : [],
                                           showsAll: $showsAllCompletions, delete: deleteCompletion)
                }
                GiftSection(rows: giftRows(for: page, settings: settings), contact: id, open: openGift)
                switch historyLayout {
                case .separate:
                    LifeEventSection(events: page.person.details.lifeEvents.events, contact: id, open: openLifeEvent)
                    ActivitySections(activities: page.activities, contact: id, open: openActivity)
                    NotesSection(rows: noteRows(page.person.details.notes), contact: id, open: openNote)
                case .timeline:
                    TimelineSections(items: page.timeline(completions: reminderHistory?.completions ?? []),
                                     contact: id, openNote: openNote, openActivity: openActivity,
                                     openLifeEvent: openLifeEvent,
                                     deletion: reminderHistory?.deletion ?? .idle, deleteCompletion: deleteCompletion)
                    if let openNote, let openActivity {
                        Section {
                            Button("Add Note", systemImage: "plus") { openNote(.new(in: .contact(id))) }
                            Button("Add Activity", systemImage: "plus") { openActivity(.new(in: .contact(id))) }
                            if let openLifeEvent { AddLifeEventButton(contact: id, open: openLifeEvent) }
                        }
                    }
                }
                if model.canEdit {
                    Section { archiveButton(page.person) }
                }
            }
            // On the list and not around the alerts: a disabled alert button does nothing.
            .disabled(opensNoEditor)
            .navigationTitle(page.person.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if model.canEdit {
                    Button("Edit") { contactEditor = model.editor(.existing(id)) }
                        .disabled(opensNoEditor)
                        .accessibilityIdentifier("contact-edit")
                }
            }
            .sheet(item: $noteEditor) { NoteEditorSheet(editor: $0) }
            .sheet(item: $reminderEditor) { ReminderEditorSheet(editor: $0) }
            .sheet(item: $activityEditor) { ActivityEditorSheet(editor: $0) }
            .sheet(item: $relationshipEditor) { RelationshipEditorSheet(editor: $0, owner: id) }
            .sheet(item: $jobEditor) { JobEditorSheet(editor: $0) }
            .sheet(item: $lifeEventEditor) { LifeEventEditorSheet(editor: $0) }
            .sheet(item: $giftEditor) { GiftEditorSheet(editor: $0) }
            .confirmationDialog(archiveConfirmation(page.person).title, isPresented: $confirmingArchive,
                                titleVisibility: .visible) {
                Button("Archive Contact", role: .destructive) { setArchived(true) }
            } message: {
                Text(archiveConfirmation(page.person).message)
            }
            .completionAlert($completion, noun: "reminder")
            // Runs again each time the page reappears, so a completion made on the Reminders tab shows.
            .task {
                if reminderHistory == nil { reminderHistory = model.reminderHistory(for: id) }
                await reminderHistory?.load()
            }
            .onChange(of: completion?.phase) { _, phase in
                // A skip logs nothing.
                guard phase == .finished, completion?.action == .complete else { return }
                Task { await reminderHistory?.load() }
            }
            .reminderHistoryAlert(reminderHistory)
            .birthdayReminderAlert(birthdayReminder)
            .photoAlert(photoUpload)
            .onChange(of: pickedPhoto) { _, item in
                guard let item else { return }
                pickedPhoto = nil
                guard photoUpload?.isBusy != true, let uploader = model.photoUploader(for: id) else { return }
                photoUpload = uploader
                Task { await uploader.pick { try await item.loadTransferable(type: Data.self) } }
            }
            .fullScreenCover(item: croppedPhoto) { picked in
                PhotoCropView(picked: picked, cancel: { photoUpload?.cancel() }, choose: { crop in
                    guard let photoUpload else { return }
                    Task { await photoUpload.choose(crop) }
                })
            }
        } else if model.snapshot == nil {
            // A widget can open this page before the launch's first snapshot (#143).
            FirstLoadView()
        } else {
            ContentUnavailableView(
                "Contact Not Found",
                systemImage: "person.crop.circle.badge.questionmark",
                description: Text("It may have been deleted since the last refresh.")
            )
        }
    }

    private func header(_ person: Person, birthday: PartialDate?, isSelf: Bool) -> some View {
        HStack(spacing: 16) {
            Avatar(person: person, size: 96, resolution: .full)
                .overlay { if model.canEdit { photoControl(person) } }
            VStack(alignment: .leading, spacing: 4) {
                Text(person.displayName)
                    .font(.title2.bold())
                if let birthday {
                    Label(birthday.formatted(ageOn: person.ageReference), systemImage: "gift")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if let circles = headerCircles(for: person) {
                    Label(circles, systemImage: "circle.grid.2x2")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Circles: \(circles)")
                        .accessibilityIdentifier("contact-circles")
                }
                if isSelf {
                    Text("Me")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("contact-me")
                }
                if person.isArchived {
                    Text("Archived")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }

    /// Meerkat's web app switch: on when the snapshot holds the birthday's reminder. While a change
    /// is sent, it shows where it is going.
    private func birthdayReminderToggle(_ person: Person, birthday: PartialDate) -> some View {
        let busy = birthdayReminder?.isBusy == true
        let held = BirthdayReminder.find(in: person.details.reminders.reminders, for: birthday) != nil
        let isOn = Binding(get: {
            switch birthdayReminder?.current {
            case .add?, .addAfterCreate?: true
            case .remove?: false
            case .follow?, nil: held
            }
        }, set: { on in
            guard let writer = birthdayReminderWriter() else { return }
            Task { await writer.setReminder(on, birthday: birthday, name: person.firstLastName) }
        })
        return Toggle(isOn: isOn) {
            HStack {
                Label("Birthday Reminder", systemImage: "bell")
                if busy { ProgressView() }
            }
        }
        .disabled(busy)
        .accessibilityIdentifier("contact-birthday-reminder")
    }

    /// Archive asks first, as Meerkat's web app does: it deletes the reminders. Unarchive doesn't.
    /// While a change is sent, the button shows where it is going.
    private func archiveButton(_ person: Person) -> some View {
        let archiving = if case .sending(let archived)? = archiver?.phase { archived } else { !person.isArchived }
        let busy = archiver?.isBusy == true
        return Button {
            if person.isArchived { setArchived(false) } else { confirmingArchive = true }
        } label: {
            HStack {
                Label(archiving ? "Archive Contact" : "Unarchive Contact", systemImage: "archivebox")
                if busy {
                    Spacer()
                    ProgressView()
                }
            }
        }
        .disabled(busy)
        .accessibilityIdentifier(archiving ? "contact-archive" : "contact-unarchive")
    }

    private func archiveConfirmation(_ person: Person) -> (title: String, message: String) {
        ContactResource.archiveConfirmation(name: person.displayName)
    }

    /// In its own task, so it lands even if the page goes away.
    private func deleteCompletion(_ id: UInt) {
        Task { await reminderHistory?.delete(id) }
    }

    /// In its own task, so it lands even if the page goes away.
    private func setArchived(_ archived: Bool) {
        guard archiver?.isBusy != true, let writer = model.contactArchiver(for: id) else { return }
        archiver = writer
        Task { await writer.set(archived) }
    }

    /// Keeps the birthday reminder in step with a saved birthday, in its own task, so it lands even
    /// if the page goes away.
    private func followBirthday(after editor: RecordEditor<ContactResource>) {
        guard let change = editor.birthdayChange, let writer = birthdayReminderWriter() else { return }
        Task { await writer.follow(change) }
    }

    /// While the offer waits or the reminders go. The offer, or the alert of a failed delete, would close
    /// an editor opened meanwhile, and its draft would be lost (seen on iOS 27.2).
    private var opensNoEditor: Bool { closedEditor != nil || reminderDeleter?.isBusy == true }

    private func contactEditorClosed() {
        if model.directory.person(id) == nil { return dismiss() }
        if savedEditor?.reminderDeletionOffer(in: model.directory) != nil { closedEditor = savedEditor }
        savedEditor = nil
    }

    /// The offer waits for the birthday follow-up of the same save and for its alert: both write the
    /// contact's reminders, and SwiftUI drops a second alert while one is up.
    private var canOfferReminders: Bool {
        closedEditor != nil && birthdayReminder?.isBusy != true && birthdayReminder?.alert == nil
    }

    private func offerReminders() {
        reminderOffer = closedEditor?.reminderDeletionOffer(in: model.directory)
        closedEditor = nil
    }

    private var offersReminders: Binding<Bool> {
        Binding(get: { reminderOffer != nil }, set: { if !$0 { reminderOffer = nil } })
    }

    /// In its own task, so it lands even if the page goes away.
    private func deleteReminders(_ offer: ReminderDeletionOffer) {
        guard let deleter = model.reminderDeleter(for: id) else { return }
        reminderDeleter = deleter
        Task { await deleter.delete(offer.ids) }
    }

    /// The busy writer, so a new action waits for it, or a new one for the account signed in now.
    private func birthdayReminderWriter() -> BirthdayReminderWriter? {
        if let current = birthdayReminder, current.isBusy { return current }
        birthdayReminder = model.birthdayReminderWriter(for: id)
        return birthdayReminder
    }

    /// The picked photo while the crop screen waits for the user. Choose and Cancel move the
    /// uploader on, which closes the screen.
    private var croppedPhoto: Binding<PickedPhoto?> {
        Binding(get: { if case .cropping(let picked)? = photoUpload?.phase { picked } else { nil } },
                set: { if $0 == nil { photoUpload?.cancel() } })
    }

    /// Over the avatar, so the photo keeps its own label for VoiceOver and the picker follows it.
    /// The picker runs outside the app: no Photos permission.
    /// Where a photo can also be removed, the tap opens a menu first.
    private func photoControl(_ person: Person) -> some View {
        let busy = photoUpload?.isBusy == true
        return Group {
            if model.canRemovePhoto(of: person) {
                Menu {
                    Button("Choose Photo", systemImage: "photo") { showsPhotoPicker = true }
                        .accessibilityIdentifier("contact-photo-choose")
                    Button("Remove Photo", systemImage: "trash", role: .destructive) { confirmingPhotoRemoval = true }
                        .accessibilityIdentifier("contact-photo-remove")
                } label: {
                    photoBadge(busy: busy)
                }
            } else {
                Button { showsPhotoPicker = true } label: { photoBadge(busy: busy) }
            }
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .photosPicker(isPresented: $showsPhotoPicker, selection: $pickedPhoto, matching: .images)
        .confirmationDialog("Remove the photo of \(person.displayName)?", isPresented: $confirmingPhotoRemoval,
                            titleVisibility: .visible) {
            Button("Remove Photo", role: .destructive) { removePhoto() }
                .accessibilityIdentifier("contact-photo-confirm-remove")
        } message: {
            Text("This can’t be undone.")
        }
        .accessibilityLabel("Change Photo")
        .accessibilityValue(photoUpload?.phase == .removing ? "Removing" : busy ? "Uploading" : "")
        .accessibilityIdentifier("contact-photo-change")
    }

    /// In its own task, so it lands even if the page goes away.
    private func removePhoto() {
        guard photoUpload?.isBusy != true, let uploader = model.photoUploader(for: id) else { return }
        photoUpload = uploader
        Task { await uploader.remove() }
    }

    private func photoBadge(busy: Bool) -> some View {
        ZStack {
            Circle().fill(busy ? AnyShapeStyle(.black.opacity(0.4)) : AnyShapeStyle(.clear))
            if busy {
                ProgressView()
                    .tint(.white)
            } else {
                // Fixed like the avatar under it: at large text sizes a scaled badge covered the photo.
                Image(systemName: "pencil.circle.fill")
                    .font(.system(size: 28))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .tint)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
        }
        .contentShape(Circle())
    }
}

private struct DetailSectionView: View {
    let section: DetailSection

    var body: some View {
        Section(section.title) {
            ForEach(Array(section.rows.enumerated()), id: \.offset) { _, row in
                DetailRowView(row: row)
            }
        }
    }
}

/// Notes with their ids, then Add Note when the app can edit. No notes and no editing, no section.
private struct NotesSection: View {
    let rows: [NoteRow]
    let contact: ContactID
    let open: ((EditTarget<NoteResource>) -> Void)?

    var body: some View {
        if !rows.isEmpty || open != nil {
            Section("Notes") {
                ForEach(rows) { item in
                    DetailRowView(row: item.row, onTap: open.map { open in { open(.existing(item.id)) } })
                    NotePhoto(note: item.note)
                }
                if let open {
                    Button("Add Note", systemImage: "plus") { open(.new(in: .contact(contact))) }
                }
            }
        }
    }
}

/// Life events, then Add Life Event when the app can edit. No events and no editing, no section.
private struct LifeEventSection: View {
    let events: [LifeEvent]
    let contact: ContactID
    let open: ((EditTarget<LifeEventResource>) -> Void)?

    var body: some View {
        if !events.isEmpty || open != nil {
            Section("Life Events") {
                ForEach(events) { LifeEventRowView(event: $0, contact: contact, open: open) }
                if let open { AddLifeEventButton(contact: contact, open: open) }
            }
        }
    }
}

private struct LifeEventRowView: View {
    let event: LifeEvent
    let contact: ContactID
    let open: ((EditTarget<LifeEventResource>) -> Void)?

    var body: some View {
        DetailRowView(row: lifeEventRow(event),
                      onTap: open.map { open in { open(.existing(LifeEventKey(contact: contact, id: event.id))) } })
    }
}

private struct AddLifeEventButton: View {
    let contact: ContactID
    let open: (EditTarget<LifeEventResource>) -> Void

    var body: some View {
        Button("Add Life Event", systemImage: "plus") { open(.new(in: contact)) }
            .accessibilityIdentifier("life-event-add")
    }
}

/// Gifts, each with its link, then Add Gift when the app can edit. No gifts and no editing, no section.
private struct GiftSection: View {
    let rows: [GiftRow]
    let contact: ContactID
    let open: ((EditTarget<GiftResource>) -> Void)?

    var body: some View {
        if !rows.isEmpty || open != nil {
            Section("Gifts") {
                ForEach(rows) { row in
                    Group {
                        if let open {
                            Button { open(.existing(row.id)) } label: { GiftRowView(row: row) }
                                .accessibilityHint("Opens the editor")
                        } else {
                            GiftRowView(row: row)
                        }
                    }
                    .contextMenu {
                        Button("Copy", systemImage: "doc.on.doc") {
                            UIPasteboard.general.string = [row.title, row.description].filter { !$0.isEmpty }.joined(separator: "\n")
                        }
                    }
                    .accessibilityIdentifier("gift-row")
                    if let link = row.link {
                        Link(destination: link) {
                            Label { HostNameText(link.host() ?? link.absoluteString) } icon: { Image(systemName: "link") }
                        }
                        .contextMenu {
                            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = link.absoluteString }
                        }
                        .accessibilityIdentifier("gift-link")
                    }
                }
                if let open {
                    Button("Add Gift", systemImage: "plus") { open(.new(in: contact)) }
                        .accessibilityIdentifier("gift-add")
                }
            }
        }
    }
}

private struct GiftRowView: View {
    let row: GiftRow

    // Color.primary and Color.secondary, not .primary: inside a Button, the styles resolve to the tint.
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(row.title)
                .font(.headline)
            Text(row.caption)
                .font(.subheadline)
                .foregroundStyle(Color.secondary)
            if !row.description.isEmpty { Text(row.description) }
            if let others = row.others {
                Text(others)
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
            }
        }
        .foregroundStyle(Color.primary)
        .accessibilityElement(children: .combine)
    }
}

private struct DetailRowView: View {
    let row: DetailRow
    var onTap: (() -> Void)?

    var body: some View {
        if row.isEmpty {
            content(Text(row.value).foregroundStyle(Color.secondary).accessibilityLabel("Empty"))
                .accessibilityIdentifier("detail-empty")
        } else {
            filled
        }
    }

    private var filled: some View {
        Group {
            if let url = row.action?.url {
                Link(destination: url) { content(Text(row.value)) }
            } else if let onTap {
                // Color.primary, not .primary: inside a Button, .primary resolves to the tint.
                Button(action: onTap) { content(Text(row.value)).foregroundStyle(Color.primary) }
                    .accessibilityHint("Opens the editor")
            } else {
                content(Text(row.value))
            }
        }
        .contextMenu {
            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = row.value }
            ForEach(row.action?.menuLinks ?? [], id: \.self) { link in
                switch link.kind {
                case .message: Link(destination: link.url) { Label("Message", systemImage: "message") }
                case .faceTime: Link(destination: link.url) { Label("FaceTime", systemImage: "video") }
                }
            }
        }
        .accessibilityIdentifier(identifier)
    }

    private func content(_ value: Text) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(row.label)
                .font(.subheadline)
                .foregroundStyle(Color.secondary)
            value
        }
        .accessibilityElement(children: .combine)
    }

    private var identifier: String {
        switch row.action {
        case .call: "detail-call"
        case .mail: "detail-mail"
        case .map: "detail-map"
        case .open: "detail-website"
        case nil: "detail-text"
        }
    }
}

/// The jobs as `detailSections` words them, each opening its editor, then Add Job. Only when the
/// app can edit; otherwise the page shows the read-only section.
private struct JobSection: View {
    let title: String
    let jobs: [Job]
    let contact: ContactID
    let open: (EditTarget<JobResource>) -> Void

    var body: some View {
        Section(title) {
            ForEach(jobs) { job in
                DetailRowView(row: jobRow(job)) { open(.existing(JobKey(contact: contact, id: job.id))) }
            }
            Button("Add Job", systemImage: "plus") { open(.new(in: contact)) }
                .accessibilityIdentifier("job-add")
        }
    }
}

/// Reminders, then Add Reminder when the app can edit. No reminders and no editing, no section.
private struct ReminderSection: View {
    @Environment(AppModel.self) private var model
    let rows: [ReminderRow]
    let contact: ContactID
    let open: ((EditTarget<ReminderResource>) -> Void)?
    @Binding var completion: RecordCompleter<ReminderResource>?

    var body: some View {
        if !rows.isEmpty || open != nil {
            Section("Reminders") {
                ForEach(rows) { row in
                    Group {
                        if let open {
                            // Color.primary, not .primary: inside a Button, .primary resolves to the tint.
                            Button { open(.existing(row.id)) } label: {
                                ReminderRowView(row: row).foregroundStyle(Color.primary)
                            }
                            .accessibilityHint("Opens the editor")
                        } else {
                            ReminderRowView(row: row)
                        }
                    }
                    .reminderActions(row, completing: completion?.key == row.id && completion?.isBusy == true,
                                     complete: model.canComplete(ReminderResource.self, row.id)
                                         ? { completion = model.startCompleting(row.id, after: completion) } : nil,
                                     skip: model.canComplete(ReminderResource.self, row.id, .skip)
                                         ? { completion = model.startCompleting(row.id, .skip, after: completion) } : nil)
                    .accessibilityIdentifier(row.isOverdue ? "reminder-overdue" : "reminder-row")
                }
                if let open {
                    Button("Add Reminder", systemImage: "plus") { open(.new(in: contact)) }
                }
            }
        }
    }
}

/// One section per activity, so its participants stay with it; only the first carries the
/// header. Add Activity follows when the app can edit. No activities and no editing, no sections.
private struct ActivitySections: View {
    let activities: [ActivityEntry]
    let contact: ContactID
    let open: ((EditTarget<ActivityResource>) -> Void)?

    var body: some View {
        ForEach(Array(activities.enumerated()), id: \.element.id) { index, item in
            ActivitySection(item: item, header: index == 0 ? "Activities" : nil, open: open)
        }
        if let open {
            Section {
                Button("Add Activity", systemImage: "plus") { open(.new(in: .contact(contact))) }
            } header: {
                if activities.isEmpty { Text("Activities") }
            }
        }
    }
}

/// One section per entry, like the cards on Meerkat's web timeline; only the first carries the
/// header.
private struct TimelineSections: View {
    let items: [TimelineItem]
    let contact: ContactID
    let openNote: ((EditTarget<NoteResource>) -> Void)?
    let openActivity: ((EditTarget<ActivityResource>) -> Void)?
    let openLifeEvent: ((EditTarget<LifeEventResource>) -> Void)?
    let deletion: ReminderHistory.Deletion
    let deleteCompletion: (UInt) -> Void

    var body: some View {
        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
            let header = index == 0 ? "Timeline" : nil
            switch item {
            case .note(let item):
                Section {
                    DetailRowView(row: item.row, onTap: openNote.map { open in { open(.existing(item.id)) } })
                    NotePhoto(note: item.note)
                } header: {
                    if let header { Text(header) }
                }
            case .activity(let activity):
                ActivitySection(item: activity, header: header, open: openActivity)
            case .completion(let completion):
                Section {
                    ReminderCompletionRow(completion: completion, inTimeline: true, deletion: deletion,
                                          delete: deleteCompletion)
                } header: {
                    if let header { Text(header) }
                }
            case .lifeEvent(let event):
                Section {
                    LifeEventRowView(event: event, contact: contact, open: openLifeEvent)
                } header: {
                    if let header { Text(header) }
                }
            }
        }
    }
}

struct ActivitySection: View {
    let item: ActivityEntry
    let header: String?
    var photoHeight: CGFloat? = rowPhotoHeight
    let open: ((EditTarget<ActivityResource>) -> Void)?

    var body: some View {
        Section {
            Group {
                if let open {
                    Button { open(.existing(item.id)) } label: { ActivityRow(activity: item.activity) }
                        .accessibilityHint("Opens the editor")
                } else {
                    ActivityRow(activity: item.activity)
                }
            }
            .accessibilityIdentifier("activity-row")
            ActivityPhoto(activity: item.activity, maxHeight: photoHeight)
            ForEach(item.people) { person in
                NavigationLink(value: person.id) {
                    Label(person.displayName, systemImage: "person")
                }
                .accessibilityIdentifier("activity-participant")
            }
        } header: {
            if let header { Text(header) }
        }
    }
}

struct ActivityRow: View {
    let activity: Activity

    // Color.primary and Color.secondary, not .primary: inside a Button, the styles resolve to the tint.
    var body: some View {
        let location = activity.location.trimmingCharacters(in: .whitespacesAndNewlines)
        let description = activity.description.trimmingCharacters(in: .whitespacesAndNewlines)
        VStack(alignment: .leading, spacing: 4) {
            Text(activity.title)
                .font(.headline)
            Text(activity.formattedDays)
                .font(.subheadline)
                .foregroundStyle(Color.secondary)
            if !location.isEmpty {
                Label(location, systemImage: "mappin.and.ellipse")
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
            }
            if !description.isEmpty {
                Text(description)
                    .padding(.top, 2)
            }
        }
        .foregroundStyle(Color.primary)
        .accessibilityElement(children: .combine)
    }
}

private struct TieRow: View {
    let tie: Tie
    let gender: String?
    let birthday: PartialDate?
    let dates: String?
    /// Opens the editor. A tap on a linked tie opens the contact, so its editor is a swipe away.
    let edit: (() -> Void)?

    var body: some View {
        switch tie.other {
        case .contact(let person):
            NavigationLink(value: person.id) { label }
                .swipeActions(edge: .trailing) {
                    if let edit { Button("Edit", systemImage: "pencil", action: edit) }
                }
                .contextMenu {
                    if let edit { Button("Edit Relationship", systemImage: "pencil", action: edit) }
                }
                .accessibilityIdentifier("tie-row-linked")
        case .unlinked:
            if let edit {
                Button(action: edit) { label }
                    .accessibilityHint("Opens the editor")
                    .accessibilityIdentifier("tie-row-unlinked")
            } else {
                label
                    .accessibilityIdentifier("tie-row-unlinked")
            }
        }
    }

    // Color.primary and Color.secondary, not .primary: inside a Button, the styles resolve to the tint.
    private var label: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text([tie.caption, gender].compactMap(\.self).joined(separator: " · "))
                .font(.subheadline)
                .foregroundStyle(Color.secondary)
            Text(tie.other.displayName)
            if let dates {
                Text(dates)
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
            }
            if let birthday {
                Label(birthday.formatted(ageOn: tie.other.ageReference), systemImage: "gift")
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
            }
        }
        .foregroundStyle(Color.primary)
        .accessibilityElement(children: .combine)
    }
}
