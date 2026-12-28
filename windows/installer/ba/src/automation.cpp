#include "automation.h"

#include "window.h"

namespace verqis::setup {

namespace {

bool Accessible(const Element& element) {
  return element.kind != Kind::Rule && !(element.kind == Kind::Text && element.text == L"·");
}

CONTROLTYPEID ControlType(Kind kind) {
  switch (kind) {
    case Kind::Primary:
    case Kind::Secondary:
    case Kind::Minimize:
    case Kind::Close:
    case Kind::Globe:
    case Kind::Option:
      return UIA_ButtonControlTypeId;
    case Kind::Toggle:
      return UIA_CheckBoxControlTypeId;
    case Kind::Link:
      return UIA_HyperlinkControlTypeId;
    case Kind::Text:
    case Kind::Rule:
      break;
  }
  return UIA_TextControlTypeId;
}

HRESULT String(VARIANT* value, const std::wstring& text) {
  value->vt = VT_BSTR;
  value->bstrVal = ::SysAllocString(text.c_str());
  return value->bstrVal ? S_OK : E_OUTOFMEMORY;
}

void Bool(VARIANT* value, bool flag) {
  value->vt = VT_BOOL;
  value->boolVal = flag ? VARIANT_TRUE : VARIANT_FALSE;
}

class AutomationElement : public IRawElementProviderSimple,
                          public IRawElementProviderFragment,
                          public IInvokeProvider,
                          public IToggleProvider {
 public:
  AutomationElement(AutomationRoot* root, int accessible)
      : root_(root), accessible_(accessible), generation_(root->window() ? root->window()->Generation() : -1) {
    root_->AddRef();
  }

  IFACEMETHODIMP_(ULONG) AddRef() override { return ++references_; }

  IFACEMETHODIMP_(ULONG) Release() override {
    const ULONG count = --references_;
    if (count == 0) {
      root_->Release();
      delete this;
    }
    return count;
  }

  IFACEMETHODIMP QueryInterface(REFIID riid, void** object) override {
    if (!object) {
      return E_INVALIDARG;
    }
    *object = nullptr;
    if (riid == __uuidof(IUnknown) || riid == __uuidof(IRawElementProviderSimple)) {
      *object = static_cast<IRawElementProviderSimple*>(this);
    } else if (riid == __uuidof(IRawElementProviderFragment)) {
      *object = static_cast<IRawElementProviderFragment*>(this);
    } else if (riid == __uuidof(IInvokeProvider)) {
      *object = static_cast<IInvokeProvider*>(this);
    } else if (riid == __uuidof(IToggleProvider)) {
      *object = static_cast<IToggleProvider*>(this);
    } else {
      return E_NOINTERFACE;
    }
    AddRef();
    return S_OK;
  }

  IFACEMETHODIMP get_ProviderOptions(ProviderOptions* options) override {
    *options = static_cast<ProviderOptions>(ProviderOptions_ServerSideProvider | ProviderOptions_UseComThreading);
    return S_OK;
  }

  IFACEMETHODIMP GetPatternProvider(PATTERNID pattern, IUnknown** provider) override {
    *provider = nullptr;
    const Element* element = Target();
    if (!element) {
      return UIA_E_ELEMENTNOTAVAILABLE;
    }
    if (pattern == UIA_TogglePatternId && element->kind == Kind::Toggle) {
      *provider = static_cast<IToggleProvider*>(this);
    } else if (pattern == UIA_InvokePatternId && element->Focusable() && element->kind != Kind::Toggle) {
      *provider = static_cast<IInvokeProvider*>(this);
    }
    if (*provider) {
      AddRef();
    }
    return S_OK;
  }

  IFACEMETHODIMP GetPropertyValue(PROPERTYID property, VARIANT* value) override {
    value->vt = VT_EMPTY;
    const Element* element = Target();
    if (!element) {
      return UIA_E_ELEMENTNOTAVAILABLE;
    }
    switch (property) {
      case UIA_ControlTypePropertyId:
        value->vt = VT_I4;
        value->lVal = ControlType(element->kind);
        return S_OK;
      case UIA_NamePropertyId:
        return String(value, element->text);
      case UIA_HelpTextPropertyId:
        return element->hint.empty() ? S_OK : String(value, element->hint);
      case UIA_AutomationIdPropertyId:
        return String(value, L"element" + std::to_wstring(accessible_));
      case UIA_IsKeyboardFocusablePropertyId:
        Bool(value, element->Focusable());
        return S_OK;
      case UIA_HasKeyboardFocusPropertyId:
        Bool(value, root_->window()->Focused() == root_->ToElement(accessible_));
        return S_OK;
      case UIA_IsEnabledPropertyId:
      case UIA_IsControlElementPropertyId:
      case UIA_IsContentElementPropertyId:
        Bool(value, true);
        return S_OK;
    }
    return S_OK;
  }

  IFACEMETHODIMP get_HostRawElementProvider(IRawElementProviderSimple** provider) override {
    *provider = nullptr;
    return S_OK;
  }

  IFACEMETHODIMP Navigate(NavigateDirection direction, IRawElementProviderFragment** element) override {
    *element = nullptr;
    if (!Target()) {
      return UIA_E_ELEMENTNOTAVAILABLE;
    }
    switch (direction) {
      case NavigateDirection_Parent:
        *element = static_cast<IRawElementProviderFragment*>(root_);
        root_->AddRef();
        break;
      case NavigateDirection_NextSibling:
        *element = root_->Child(accessible_ + 1);
        break;
      case NavigateDirection_PreviousSibling:
        *element = root_->Child(accessible_ - 1);
        break;
      default:
        break;
    }
    return S_OK;
  }

  IFACEMETHODIMP GetRuntimeId(SAFEARRAY** id) override {
    *id = ::SafeArrayCreateVector(VT_I4, 0, 2);
    if (!*id) {
      return E_OUTOFMEMORY;
    }
    LONG index = 0;
    int part = UiaAppendRuntimeId;
    ::SafeArrayPutElement(*id, &index, &part);
    index = 1;
    part = generation_ * 1000 + accessible_;
    ::SafeArrayPutElement(*id, &index, &part);
    return S_OK;
  }

  IFACEMETHODIMP get_BoundingRectangle(UiaRect* rect) override {
    const Element* element = Target();
    if (!element) {
      return UIA_E_ELEMENTNOTAVAILABLE;
    }
    const RECT screen = root_->window()->ScreenRect(root_->window()->Visible(*element));
    *rect = UiaRect{static_cast<double>(screen.left), static_cast<double>(screen.top),
                    static_cast<double>(screen.right - screen.left), static_cast<double>(screen.bottom - screen.top)};
    return S_OK;
  }

  IFACEMETHODIMP GetEmbeddedFragmentRoots(SAFEARRAY** roots) override {
    *roots = nullptr;
    return S_OK;
  }

  IFACEMETHODIMP SetFocus() override {
    if (!Target()) {
      return UIA_E_ELEMENTNOTAVAILABLE;
    }
    root_->window()->FocusElement(root_->ToElement(accessible_));
    return S_OK;
  }

  IFACEMETHODIMP get_FragmentRoot(IRawElementProviderFragmentRoot** root) override {
    *root = root_;
    root_->AddRef();
    return S_OK;
  }

  IFACEMETHODIMP Invoke() override { return Press(); }

  IFACEMETHODIMP Toggle() override { return Press(); }

  IFACEMETHODIMP get_ToggleState(ToggleState* state) override {
    const Element* element = Target();
    if (!element) {
      return UIA_E_ELEMENTNOTAVAILABLE;
    }
    *state = element->on ? ToggleState_On : ToggleState_Off;
    return S_OK;
  }

 private:
  const Element* Target() const {
    const Window* window = root_->window();
    if (!window || window->Generation() != generation_) {
      return nullptr;
    }
    const int index = root_->ToElement(accessible_);
    const auto& elements = window->Elements();
    return index >= 0 && index < static_cast<int>(elements.size()) ? &elements[index] : nullptr;
  }

  HRESULT Press() {
    const Element* element = Target();
    if (!element || !element->Focusable()) {
      return UIA_E_ELEMENTNOTAVAILABLE;
    }
    ::PostMessageW(root_->window()->hwnd(), kAutomationInvoke, static_cast<WPARAM>(root_->ToElement(accessible_)),
                   static_cast<LPARAM>(generation_));
    return S_OK;
  }

  std::atomic<ULONG> references_{1};
  AutomationRoot* root_;
  int accessible_;
  int generation_;
};

}  // namespace

ULONG AutomationRoot::AddRef() {
  return ++references_;
}

ULONG AutomationRoot::Release() {
  const ULONG count = --references_;
  if (count == 0) {
    delete this;
  }
  return count;
}

HRESULT AutomationRoot::QueryInterface(REFIID riid, void** object) {
  if (!object) {
    return E_INVALIDARG;
  }
  *object = nullptr;
  if (riid == __uuidof(IUnknown) || riid == __uuidof(IRawElementProviderSimple)) {
    *object = static_cast<IRawElementProviderSimple*>(this);
  } else if (riid == __uuidof(IRawElementProviderFragment)) {
    *object = static_cast<IRawElementProviderFragment*>(this);
  } else if (riid == __uuidof(IRawElementProviderFragmentRoot)) {
    *object = static_cast<IRawElementProviderFragmentRoot*>(this);
  } else {
    return E_NOINTERFACE;
  }
  AddRef();
  return S_OK;
}

int AutomationRoot::AccessibleCount() const {
  if (!window_) {
    return 0;
  }
  const auto& elements = window_->Elements();
  return static_cast<int>(std::count_if(elements.begin(), elements.end(), Accessible));
}

int AutomationRoot::ToElement(int accessible) const {
  if (!window_ || accessible < 0) {
    return -1;
  }
  const auto& elements = window_->Elements();
  for (int i = 0; i < static_cast<int>(elements.size()); ++i) {
    if (Accessible(elements[i]) && accessible-- == 0) {
      return i;
    }
  }
  return -1;
}

int AutomationRoot::ToAccessible(int element) const {
  if (!window_ || element < 0) {
    return -1;
  }
  const auto& elements = window_->Elements();
  if (element >= static_cast<int>(elements.size()) || !Accessible(elements[element])) {
    return -1;
  }
  return static_cast<int>(std::count_if(elements.begin(), elements.begin() + element, Accessible));
}

IRawElementProviderFragment* AutomationRoot::Child(int accessible) {
  if (!window_ || accessible < 0 || accessible >= AccessibleCount()) {
    return nullptr;
  }
  return new (std::nothrow) AutomationElement(this, accessible);
}

HRESULT AutomationRoot::get_ProviderOptions(ProviderOptions* options) {
  *options = static_cast<ProviderOptions>(ProviderOptions_ServerSideProvider | ProviderOptions_UseComThreading);
  return S_OK;
}

HRESULT AutomationRoot::GetPatternProvider(PATTERNID, IUnknown** provider) {
  *provider = nullptr;
  return S_OK;
}

HRESULT AutomationRoot::GetPropertyValue(PROPERTYID property, VARIANT* value) {
  value->vt = VT_EMPTY;
  if (!window_) {
    return UIA_E_ELEMENTNOTAVAILABLE;
  }
  if (property == UIA_NamePropertyId && !window_->Name().empty()) {
    return String(value, window_->Name());
  }
  return S_OK;
}

HRESULT AutomationRoot::get_HostRawElementProvider(IRawElementProviderSimple** provider) {
  if (!window_) {
    *provider = nullptr;
    return UIA_E_ELEMENTNOTAVAILABLE;
  }
  return ::UiaHostProviderFromHwnd(window_->hwnd(), provider);
}

HRESULT AutomationRoot::Navigate(NavigateDirection direction, IRawElementProviderFragment** element) {
  *element = nullptr;
  if (direction == NavigateDirection_FirstChild) {
    *element = Child(0);
  } else if (direction == NavigateDirection_LastChild) {
    *element = Child(AccessibleCount() - 1);
  }
  return S_OK;
}

HRESULT AutomationRoot::GetRuntimeId(SAFEARRAY** id) {
  *id = nullptr;
  return S_OK;
}

HRESULT AutomationRoot::get_BoundingRectangle(UiaRect* rect) {
  *rect = UiaRect{};
  return S_OK;
}

HRESULT AutomationRoot::GetEmbeddedFragmentRoots(SAFEARRAY** roots) {
  *roots = nullptr;
  return S_OK;
}

HRESULT AutomationRoot::SetFocus() {
  return S_OK;
}

HRESULT AutomationRoot::get_FragmentRoot(IRawElementProviderFragmentRoot** root) {
  *root = this;
  AddRef();
  return S_OK;
}

HRESULT AutomationRoot::ElementProviderFromPoint(double x, double y, IRawElementProviderFragment** element) {
  *element = nullptr;
  if (!window_) {
    return UIA_E_ELEMENTNOTAVAILABLE;
  }
  const int index = window_->ElementAt(POINT{static_cast<LONG>(x), static_cast<LONG>(y)});
  *element = Child(ToAccessible(index));
  return S_OK;
}

HRESULT AutomationRoot::GetFocus(IRawElementProviderFragment** element) {
  *element = window_ ? Child(ToAccessible(window_->Focused())) : nullptr;
  return S_OK;
}

void AutomationRoot::Changed(bool structure) {
  if (!window_ || !::UiaClientsAreListening()) {
    return;
  }
  if (structure) {
    ::UiaRaiseStructureChangedEvent(this, StructureChangeType_ChildrenInvalidated, nullptr, 0);
  }
  if (IRawElementProviderFragment* focused = Child(ToAccessible(window_->Focused()))) {
    Com<IRawElementProviderSimple> simple;
    if (SUCCEEDED(focused->QueryInterface(IID_PPV_ARGS(simple.GetAddressOf())))) {
      ::UiaRaiseAutomationEvent(simple.Get(), UIA_AutomationFocusChangedEventId);
    }
    focused->Release();
  }
}

void AutomationRoot::ToggleChanged(int index, bool on) {
  if (!window_ || !::UiaClientsAreListening()) {
    return;
  }
  if (IRawElementProviderFragment* element = Child(ToAccessible(index))) {
    Com<IRawElementProviderSimple> simple;
    if (SUCCEEDED(element->QueryInterface(IID_PPV_ARGS(simple.GetAddressOf())))) {
      VARIANT before{};
      before.vt = VT_I4;
      before.lVal = on ? ToggleState_Off : ToggleState_On;
      VARIANT after{};
      after.vt = VT_I4;
      after.lVal = on ? ToggleState_On : ToggleState_Off;
      ::UiaRaiseAutomationPropertyChangedEvent(simple.Get(), UIA_ToggleToggleStatePropertyId, before, after);
    }
    element->Release();
  }
}

}  // namespace verqis::setup
